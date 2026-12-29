"""
Media worker registry: scan + transcode + promote kuyruklarını dinler.
Tümü asyncio; CPU yoğun işler (ffmpeg) subprocess ile.
"""
import asyncio
import json
import logging
from typing import Awaitable, Callable

import aio_pika  # type: ignore

from db.connections import Connections
from workers.media_scan import MediaScanWorker
from workers.media_transcode import MediaTranscodeWorker
from workers.media_promote import MediaPromoteWorker
from workers.ai_analysis import AIAnalysisWorker
from workers.voucher_pdf import VoucherPdfWorker

log = logging.getLogger("nolbir.media")

def _compute_attempt(headers: dict, queue_name: str) -> int:
    """
    Deneme sayısı: 1 (ilk) + x-death içindeki bu kuyruk için 'rejected' sayısı.
    RabbitMQ, nack(requeue=False) → DLX → retry queue → geri dönüş akışında
    'x-death' header'ına 'rejected' kaydı ekler.
    """
    death = headers.get("x-death") or []
    if isinstance(death, list):
        for d in death:
            if isinstance(d, dict) and d.get("queue") == queue_name and d.get("reason") == "rejected":
                try:
                    return 1 + int(d.get("count", 0))
                except (TypeError, ValueError):
                    pass
    return 1

class MediaWorkerRegistry:
    """Tüm media worker'larını tek bir RabbitMQ bağlantısı altında yönetir."""

    def __init__(self, conn: Connections, rabbitmq_url: str):
        self.conn = conn
        self.url = rabbitmq_url
        self.connection: aio_pika.abc.AbstractRobustConnection | None = None
        self.channel: aio_pika.abc.AbstractChannel | None = None

        # Handler'ları kaydet
        self.scan = MediaScanWorker(conn)
        self.transcode = MediaTranscodeWorker(conn)
        self.promote = MediaPromoteWorker(conn)
        self.ai_analysis = AIAnalysisWorker(conn)
        self.voucher_pdf = VoucherPdfWorker(conn)

        # Kuyruk → handler eşlemesi
        self._handlers: dict[str, tuple[Callable, int]] = {
            "work.media_scan": (self.scan.handle, 1),
            "work.media_transcode": (self.transcode.handle, 2),
            "work.media_promote": (self.promote.handle, 4),
            "work.ai_analysis": (self.ai_analysis.handle, 1),
            "work.voucher_pdf": (self.voucher_pdf.handle, 2),
        }
        self._consumers: dict[str, str] = {}

    async def start(self):
        self.connection = await aio_pika.connect_robust(self.url)
        self.channel = await self.connection.channel()

        for queue_name, (handler, prefetch) in self._handlers.items():
            try:
                # Node tarafı (rabbitmq_init.js) kuyrukları queues.json'dan
                # kendi argümanlarıyla oluşturuyor. Python tarafı kuyruğu
                # YENİDEN DEKLARE ETMEMELİ (x-dead-letter-exchange vs. uyuşmazlığı
                # → PRECONDITION_FAILED). passive=True ile sadece "var mı" kontrolü yap.
                await self.channel.set_qos(prefetch_count=prefetch)
                queue = await self.channel.declare_queue(queue_name, passive=True)
                await queue.consume(self._wrap(handler, queue_name), no_ack=False)
                log.info("Media kuyruğu dinleniyor: %s (prefetch=%d)", queue_name, prefetch)
            except aio_pika.exceptions.ChannelPreconditionFailed as exc:
                log.error(
                    "Kuyruk argümanları uyuşmuyor: %s — %s. Node tarafındaki "
                    "rabbitmq_init.js'i çalıştırın veya kuyruğu silip yeniden oluşturun.",
                    queue_name, exc,
                )
                raise
            except aio_pika.exceptions.ChannelNotFoundEntity:
                log.warning(
                    "Kuyruk bulunamadı (henüz Node tarafından oluşturulmamış): %s. "
                    "Node sunucusunu bir kez başlatın (init.js topolojiyi kurar).",
                    queue_name,
                )
                # Kuyruk yoksa bu worker'ı atla; sunucu çalışmaya devam etsin
                continue

    async def stop(self):
        if self.channel and not self.channel.is_closed:
            await self.channel.close()
        if self.connection and not self.connection.is_closed:
            await self.connection.close()

    def status(self) -> dict:
        return {
            "connected": bool(self.connection and not self.connection.is_closed),
            "queues": list(self._handlers.keys()),
            "scan": self.scan.stats(),
            "transcode": self.transcode.stats(),
            "promote": self.promote.stats(),
            "ai_analysis": self.ai_analysis.stats(),
            "voucher_pdf": self.voucher_pdf.stats(), 
        }

    def _wrap(self, handler: Callable, queue_name: str, max_attempts: int = 5):
        async def on_message(message: aio_pika.abc.AbstractIncomingMessage):
            headers = dict(message.properties.headers or {})
            outbox_id = headers.get("outboxId")
            attempt = _compute_attempt(headers, queue_name)

            try:
                body = json.loads(message.body)
                await handler(body, headers)
                await message.ack()
            except Exception as exc:
                log.exception(
                    "%s hata (outboxId=%s, attempt=%d/%d): %s",
                    queue_name, outbox_id, attempt, max_attempts, exc,
                )
                if attempt >= max_attempts:
                    log.error(
                        "%s: mesaj %d denemede başarısız, DLQ'ya gönderiliyor (outboxId=%s)",
                        queue_name, attempt, outbox_id,
                    )
                    # DLQ'ya MANUEL publish et (nack(requeue=False) yine DLX'e gider → döngü)
                    dlq_ok = await self._publish_to_dlq(queue_name, message, exc)
                    if dlq_ok:
                        await message.ack()   # DLQ'ya yazıldı, asıl mesajı sil
                    else:
                        # DLQ publish bile başarısızsa pes et: requeue (umarım geçici)
                        await message.nack(requeue=True)
                    await self._mark_outbox_failed(outbox_id, str(exc))
                else:
                    # Normal retry: DLX (nolbir.retry) → 30sn TTL → geri döner
                    await message.nack(requeue=False)
        return on_message

    async def _publish_to_dlq(self, queue_name: str, message, exc: Exception) -> bool:
        """Mesajı <queue_name>.dlq'ya publish et. Başarılıysa True döner."""
        try:
            dlq_name = f"{queue_name}.dlq"
            # Kuyruk var mı emin ol (passive kontrol yapmadan deklare etme;
            # queues.json'da zaten tanımlı, Node oluşturmuş olmalı)
            dlq_headers = {
                **(message.properties.headers or {}),
                "x-error": str(exc)[:500],
                "x-failed-queue": queue_name,
                "x-attempts": message.properties.headers.get("x-death", []),
            }
            # x-death ve türevlerini temizle (RabbitMQ manuel header'ları)
            for k in ["x-death", "x-first-death-exchange", "x-first-death-queue",
                      "x-first-death-reason", "x-last-death-exchange",
                      "x-last-death-queue", "x-last-death-reason"]:
                dlq_headers.pop(k, None)
            await self.channel.default_exchange.publish(
                aio_pika.Message(
                    body=message.body,
                    headers=dlq_headers,
                    content_type=message.content_type,
                    delivery_mode=aio_pika.DeliveryMode.PERSISTENT,
                    correlation_id=message.correlation_id,
                ),
                routing_key=dlq_name,
            )
            return True
        except Exception as e:
            log.error("DLQ publish başarısız (queue=%s): %s", queue_name, e)
            return False

    async def _mark_outbox_failed(self, outbox_id, error_msg: str):
        if not outbox_id:
            return
        try:
            pool = await self.conn.pg
            async with pool.acquire() as conn:
                await conn.execute(
                    """
                    UPDATE nolbir_flutter.sync_outbox
                    SET sync_outbox_status = 2,
                        last_error = $2,
                        processed_at = CURRENT_TIMESTAMP
                    WHERE id = $1
                    """,
                    int(outbox_id), error_msg[:1000],
                )
        except Exception as exc:
            log.warning("sync_outbox durumu güncellenemedi (id=%s): %s", outbox_id, exc)