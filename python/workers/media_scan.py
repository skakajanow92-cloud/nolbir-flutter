"""
media_scan worker: work.media_scan kuyruğunu dinler.
- Mesaj: { outboxId, payload: {...media_assets...}, operation: 0 }
- Dosyayı MinIO'dan indirir, ClamAV'a TCP üzerinden gönderir
- Sonucu Postgres'e yazar: scan_result (0=PENDING, 1=CLEAN, 2=INFECTED, 3=ERROR)
- scan_result = 1 (CLEAN) ise promote kuyruğuna mesaj yayınlar
"""
import asyncio
import json
import logging
import os
import socket
from typing import Any

import aio_pika  # type: ignore

from db.connections import Connections

log = logging.getLogger("nolbir.media.scan")

CLAMAV_HOST = os.getenv("CLAMAV_HOST", "localhost")
CLAMAV_PORT = int(os.getenv("CLAMAV_PORT", "3310"))
CLAMAV_CHUNK = 4096

# media_assets.scan_result kodları
SCAN_PENDING = 0
SCAN_CLEAN = 1
SCAN_INFECTED = 2
SCAN_ERROR = 3


class MediaScanWorker:
    def __init__(self, conn: Connections):
        self.conn = conn
        self._processed = 0
        self._failed = 0

    def stats(self) -> dict:
        return {"processed": self._processed, "failed": self._failed}

    async def handle(self, body: dict, headers: dict) -> None:
        # body = sync_outbox.payload (doğrudan media_assets satırı)
        # headers = RabbitMQ message headers (outboxId, aggregateType, ...)
        payload = body
        asset_id = payload.get("id")
        bucket_code = payload.get("minio_bucket")
        object_key = payload.get("minio_object_key")

        if not asset_id:
            raise ValueError(
                f"media_scan: asset_id eksik (body keys: {list(payload.keys())}, "
                f"headers: {list(headers.keys())})"
            )
        if bucket_code is None:
            raise ValueError(f"media_scan: minio_bucket eksik (asset_id={asset_id})")
        if not object_key:
            raise ValueError(f"media_scan: minio_object_key eksik (asset_id={asset_id})")

        # Bucket kodu → registry adı
        bucket_name = {
            0: "media-quarantine",
            1: "media-private",
            2: "media-public",
            3: "media-hls",
            4: "media-thumbnails",
        }.get(int(bucket_code))
        if not bucket_name:
            raise ValueError(f"media_scan: bilinmeyen bucket_code={bucket_code}")

        log.info("Tarama başlıyor: asset=%s bucket=%s key=%s", asset_id, bucket_name, object_key)

        try:
            # 1) MinIO'dan indir
            data = await self.conn.minio_get_object(bucket_name, object_key)

            # 2) ClamAV'a gönder (INSTREAM protokolü)
            infected = await self._clamav_scan(data)

            # 3) Sonucu yaz
            scan_result = SCAN_INFECTED if infected else SCAN_CLEAN
            await self._update_scan_result(asset_id, scan_result)

            self._processed += 1

            # 4) Temizse promote kuyruğuna at (kuyruk yoksa Postgres trigger'ı devreye girer)
            if scan_result == SCAN_CLEAN:
                await self._enqueue_promote(asset_id, bucket_code, object_key)

            log.info(
                "Tarama bitti: asset=%s result=%s (%s)",
                asset_id, scan_result, "INFECTED" if infected else "CLEAN",
            )
        except Exception as exc:
            log.error("Tarama hatası asset=%s: %s", asset_id, exc)
            await self._update_scan_result(asset_id, SCAN_ERROR)
            self._failed += 1
            raise

    async def _clamav_scan(self, data: bytes) -> bool:
        """
        ClamAV INSTREAM protokolü:
        - 'zINSTREAM\\0' gönder
        - Her chunk: 4-byte big-endian length + data
        - Son: 0-length chunk
        - Yanıt: 'stream: OK' veya 'stream: <VIRUS> FOUND'
        """
        return await asyncio.to_thread(self._clamav_scan_sync, data)

    def _clamav_scan_sync(self, data: bytes) -> bool:
        with socket.create_connection((CLAMAV_HOST, CLAMAV_PORT), timeout=30) as sock:
            # INSTREAM
            sock.sendall(b"zINSTREAM\0")
            for i in range(0, len(data), CLAMAV_CHUNK):
                chunk = data[i : i + CLAMAV_CHUNK]
                sock.sendall(len(chunk).to_bytes(4, "big") + chunk)
            sock.sendall((0).to_bytes(4, "big"))
            # Cevap oku (stream: OK veya stream: ... FOUND)
            resp = b""
            while True:
                buf = sock.recv(1024)
                if not buf:
                    break
                resp += buf
                if b"\0" in resp or resp.endswith(b"\n"):
                    break
        text = resp.decode("utf-8", errors="replace").strip()
        log.debug("ClamAV yanıtı: %s", text)
        return "FOUND" in text

    async def _update_scan_result(self, asset_id: str, scan_result: int) -> None:
        """Postgres'i güncelle. Bu UPDATE, trg_sync_emit tarafından yakalanır → sync_outbox."""
        pool = await self.conn.pg
        # media_status: 0=UPLOADING, 1=ACTIVE, 2=QUARANTINED
        if scan_result == SCAN_CLEAN:              # 1
            new_status = 1
        elif scan_result == SCAN_INFECTED:         # 2
            new_status = 2
        else:                                      # ERROR
            new_status = None                      # dokunma (mevcut değeri koru)

        async with pool.acquire() as conn:
            if new_status is None:
                await conn.execute(
                    """
                    UPDATE nolbir_flutter.media_assets
                    SET scan_result = $1::smallint,
                        scanned_at = CURRENT_TIMESTAMP,
                        updated_at = CURRENT_TIMESTAMP
                    WHERE id = $2
                    """,
                    scan_result, asset_id,
                )
            else:
                await conn.execute(
                    """
                    UPDATE nolbir_flutter.media_assets
                    SET scan_result = $1::smallint,
                        scanned_at = CURRENT_TIMESTAMP,
                        media_status = $2::smallint,
                        updated_at = CURRENT_TIMESTAMP
                    WHERE id = $3
                    """,
                    scan_result, new_status, asset_id,
                )

    async def _enqueue_promote(self, asset_id: str, bucket_code: int, object_key: str) -> None:
        """Promote kuyruğuna mesaj at. Worker registry içinden channel'a erişemiyoruz;
        yeni kanal aç (kısa ömürlü)."""
        import aio_pika # type: ignore
        url = os.environ["RABBITMQ_URL"]
        try:
            conn = await aio_pika.connect_robust(url)
            async with conn:
                ch = await conn.channel()
                await ch.default_exchange.publish(
                    aio_pika.Message(
                        body=json.dumps({
                            "asset_id": asset_id,
                            "bucket_code": bucket_code,
                            "object_key": object_key,
                        }).encode(),
                        content_type="application/json",
                        delivery_mode=aio_pika.DeliveryMode.PERSISTENT,
                    ),
                    routing_key="work.media_promote",
                )
        except Exception as exc:
            log.warning("promote kuyruğuna mesaj atılamadı: %s (Postgres trigger'ı zaten çalışacak)", exc)