"""
Nolbir Python Server
====================
- Analiz görevleri (ProcessPoolExecutor, CPU-bound)
- Media scan (ClamAV, I/O-bound, asyncio)
- Media transcode (ffmpeg subprocess, asyncio)
- Media promote (MinIO copy, asyncio)
- Media cleanup (Postgres TTL + MinIO purge, asyncio timer)

Tüm media worker'ları ana process'te asyncio task olarak çalışır;
CPU yoğun işler (transcode) ffmpeg subprocess ile yapılır → ana event loop bloklanmaz.
"""
import asyncio
import json
import logging
import os
import sys
from concurrent.futures import ProcessPoolExecutor
from concurrent.futures.process import BrokenProcessPool
from contextlib import asynccontextmanager
from pathlib import Path

import aio_pika  # type: ignore
import uvicorn  # type: ignore
from dotenv import load_dotenv  # type: ignore
from fastapi import FastAPI  # type: ignore

# ---- .env: <proje>/shared/.env (nodejs/ ile aynı dosya) ----
ENV_PATH = Path(os.getenv("ENV_PATH") or Path(__file__).resolve().parent.parent / "shared" / ".env")
if not ENV_PATH.exists():
    sys.exit(f".env bulunamadı: {ENV_PATH}")
load_dotenv(ENV_PATH)

# env yüklendikten sonra import
from db import db_lifespan, connections, get_repository  # noqa: E402
from workers.compute import run_task  # noqa: E402
from plugins.enum_mapper import register as register_enums  # noqa: E402
from workers.media import MediaWorkerRegistry  # noqa: E402
from workers.media_cleanup import MediaCleanupScheduler  # noqa: E402
from workers.stock_alerts import StockAlertsScheduler

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
log = logging.getLogger("nolbir.py")

RABBITMQ_URL = os.environ["RABBITMQ_URL"]
APP_PORT = int(os.getenv("APP_PORT", "5000"))
ANALYSIS_QUEUES = [q.strip() for q in os.getenv("ANALYSIS_QUEUES", "analysis.tasks").split(",") if q.strip()]
ANALYSIS_RESULT_QUEUE = os.getenv("ANALYSIS_RESULT_QUEUE")
POOL_SIZE = int(os.getenv("WORKER_PROCESSES", max(1, (os.cpu_count() or 2) - 1)))

# Media kuyrukları — queues.json ile birebir
MEDIA_QUEUES = {
    "work.media_scan":      os.getenv("MEDIA_SCAN_QUEUE", "work.media_scan"),
    "work.media_transcode": os.getenv("MEDIA_TRANSCODE_QUEUE", "work.media_transcode"),
    "work.media_promote":   os.getenv("MEDIA_PROMOTE_QUEUE", "work.media_promote"),
}


class AnalysisWorker:
    """Mevcut: CPU-bound analiz görevleri (ProcessPoolExecutor)."""

    def __init__(self):
        self.pool: ProcessPoolExecutor | None = None
        self.connection: aio_pika.abc.AbstractRobustConnection | None = None
        self.channel: aio_pika.abc.AbstractChannel | None = None
        self.processed = 0
        self.failed = 0

    async def start(self):
        self.pool = ProcessPoolExecutor(max_workers=POOL_SIZE)
        self.connection = await aio_pika.connect_robust(RABBITMQ_URL)
        self.channel = await self.connection.channel()
        await self.channel.set_qos(prefetch_count=POOL_SIZE)
        for name in ANALYSIS_QUEUES:
            queue = await self.channel.declare_queue(name, durable=True)
            await queue.consume(self.on_message)
            log.info("Analiz kuyruğu dinleniyor: %s", name)
        if ANALYSIS_RESULT_QUEUE:
            await self.channel.declare_queue(ANALYSIS_RESULT_QUEUE, durable=True)

    async def stop(self):
        if self.channel and not self.channel.is_closed:
            await self.channel.close()
        if self.connection and not self.connection.is_closed:
            await self.connection.close()
        if self.pool:
            self.pool.shutdown(wait=False, cancel_futures=True)

    async def on_message(self, message: aio_pika.abc.AbstractIncomingMessage):
        task_id = None
        try:
            body = json.loads(message.body)
            task_id = body.get("id")
            loop = asyncio.get_running_loop()
            result = await loop.run_in_executor(self.pool, run_task, body["task"], body.get("payload", {}))
            response = {"id": task_id, "ok": True, "result": result}
            self.processed += 1
        except BrokenProcessPool:
            log.exception("İşçi süreç havuzu çöktü, havuz yeniden kuruluyor")
            self.pool = ProcessPoolExecutor(max_workers=POOL_SIZE)
            await message.nack(requeue=True)
            return
        except Exception as exc:
            log.warning("Görev başarısız (id=%s): %s", task_id, exc)
            response = {"id": task_id, "ok": False, "error": str(exc)}
            self.failed += 1

        await self._reply(message, response)
        await message.ack()

    async def _reply(self, message, response: dict):
        routing_key = message.reply_to or ANALYSIS_RESULT_QUEUE
        if not routing_key:
            return
        await self.channel.default_exchange.publish(
            aio_pika.Message(
                body=json.dumps(response).encode(),
                content_type="application/json",
                correlation_id=message.correlation_id,
                delivery_mode=aio_pika.DeliveryMode.PERSISTENT,
            ),
            routing_key=routing_key,
        )


# Global worker instances
analysis_worker = AnalysisWorker()
media_workers: MediaWorkerRegistry | None = None
cleanup_scheduler: MediaCleanupScheduler | None = None


@asynccontextmanager
async def lifespan(app: FastAPI):
    global media_workers, cleanup_scheduler

    # 1) DB bağlantıları
    async with db_lifespan(app) as conn:
        app.state.db = conn
        app.state.repo = get_repository(conn)

        # 2) Analysis worker (process pool)
        await analysis_worker.start()

        # 3) Media worker'lar (asyncio, tek process)
        media_workers = MediaWorkerRegistry(conn, RABBITMQ_URL)
        await media_workers.start()
        app.state.media_workers = media_workers

        # 4) Media cleanup scheduler (TTL + purge)
        cleanup_scheduler = MediaCleanupScheduler(conn, interval_seconds=900)
        await cleanup_scheduler.start()
        app.state.cleanup_scheduler = cleanup_scheduler

        stock_alerts_scheduler = StockAlertsScheduler(conn, interval_seconds=3600) 
        await stock_alerts_scheduler.start()
        app.state.stock_alerts_scheduler = stock_alerts_scheduler

        log.info("Python sunucu hazır (analiz süreç: %d, media: asyncio)", POOL_SIZE)
        yield

        await stock_alerts_scheduler.stop() 
        await cleanup_scheduler.stop()
        await media_workers.stop()
        await analysis_worker.stop()


app = FastAPI(title="Nolbir Analysis + Media Workers", lifespan=lifespan)
register_enums(app)  # app.state.enums


@app.get("/health")
async def health():
    analysis_ok = bool(analysis_worker.connection and not analysis_worker.connection.is_closed)
    media_status = media_workers.status() if media_workers else {}
    db_health = await app.state.db.health()
    db_ok = all(v is True for v in db_health.values())
    return {
        "status": "ok" if (analysis_ok and db_ok) else "degraded",
        "analysis": {
            "rabbitmq": analysis_ok,
            "queues": ANALYSIS_QUEUES,
            "processed": analysis_worker.processed,
            "failed": analysis_worker.failed,
        },
        "media": media_status,
        "databases": db_health,
    }


@app.get("/health/media")
async def health_media():
    """Media worker'larının detaylı durumu."""
    if not media_workers:
        return {"status": "not_started"}
    return media_workers.status()


if __name__ == "__main__":
    uvicorn.run(app, host="0.0.0.0", port=APP_PORT)