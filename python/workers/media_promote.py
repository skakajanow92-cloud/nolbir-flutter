"""
media_promote worker: work.media_promote kuyruğunu dinler.
- scan_result = 1 (CLEAN) olan dosyaları media-quarantine'den hedef bucket'a taşır
- Hedef bucket kategoriye göre:
    * REEL/PHOTO_POST/STORY/PROFILE_PHOTO/SECOND_HAND → media-public
    * DIRECT_MESSAGE → media-private
- media_assets.minio_bucket ve media_asset_storage_refs.bucket_name güncellenir
- Kaynak (quarantine) silinir
"""
import asyncio
import hashlib
import logging
import os
from typing import Any

from db.connections import Connections
from workers.image_resize import RESIZE_CATEGORIES, RESIZE_MIMES, resize_image

log = logging.getLogger("nolbir.media.promote")

# media_category kodları
CATEGORY_TARGET_BUCKET = {
    20: "media-public",   # SOCIAL_REEL
    21: "media-public",   # SOCIAL_PHOTO_POST
    22: "media-public",   # SOCIAL_STORY
    23: "media-public",   # PROFILE_PHOTO
    24: "media-private",  # DIRECT_MESSAGE
    25: "media-public",   # SECOND_HAND_LISTING_MEDIA
    26: "media-public",   # DATING_GALLERY
    27: "media-public",   # CHANNEL_VIDEO
    # Diğer kategoriler (identity, permit, vs.) → media-private
}
DEFAULT_TARGET = "media-private"

BUCKET_CODE = {
    "media-quarantine": 0,
    "media-private": 1,
    "media-public": 2,
    "media-hls": 3,
    "media-thumbnails": 4,
}

class MediaPromoteWorker:
    def __init__(self, conn: Connections):
        self.conn = conn
        self._processed = 0
        self._failed = 0

    def stats(self) -> dict:
        return {"processed": self._processed, "failed": self._failed}

    async def _enqueue_transcode(self, asset_id: str) -> None:
        import aio_pika, json, os # type: ignore
        url = os.environ["RABBITMQ_URL"]
        try:
            conn = await aio_pika.connect_robust(url)
            async with conn:
                ch = await conn.channel()
                await ch.default_exchange.publish(
                    aio_pika.Message(
                        body=json.dumps({"asset_id": asset_id}).encode(),
                        content_type="application/json",
                        delivery_mode=aio_pika.DeliveryMode.PERSISTENT,
                    ),
                    routing_key="work.media_transcode",
                )
        except Exception as exc:
            log.warning("transcode kuyruğuna mesaj atılamadı: %s", exc)

    async def handle(self, body: dict, headers: dict) -> None:
        # media_promote mesajı iki farklı kaynaktan gelebilir:
        #   1) media_scan worker'ının doğrudan attığı mesaj → { asset_id, ... }
        #   2) media_assets UPDATE outbox olayı → payload = media_assets satırı (id alanı)
        # Her ikisini de destekle:
        asset_id = body.get("asset_id") or body.get("id")
        if not asset_id:
            raise ValueError(
                f"media_promote: asset_id eksik (body keys: {list(body.keys())})"
            )

        # 1) DB'den güncel durumu oku (kuyruk mesajı eski olabilir)
        pool = await self.conn.pg
        async with pool.acquire() as conn:
            row = await conn.fetchrow(
                """
                SELECT id, owner_user_id, category, minio_bucket, minio_object_key,
                       scan_result, media_status, mime_type
                FROM nolbir_flutter.media_assets
                WHERE id = $1
                """,
                asset_id,
            )
        if not row:
            log.warning("Promote: asset bulunamadı: %s", asset_id)
            return

        if int(row["scan_result"] or 0) != 1:
            log.info("Promote atlandı (scan CLEAN değil): asset=%s scan=%s",
                     asset_id, row["scan_result"])
            return

        if int(row["minio_bucket"]) != 0:  # zaten taşınmış (quarantine değil)
            log.info("Promote atlandı (zaten taşınmış): asset=%s bucket=%s",
                     asset_id, row["minio_bucket"])
            return

        category = int(row["category"] or 0)
        target_bucket = CATEGORY_TARGET_BUCKET.get(category, DEFAULT_TARGET)
        object_key = row["minio_object_key"]

        log.info("Promote başlıyor: asset=%s kategori=%d → %s",
                 asset_id, category, target_bucket)

        try:
            # 2) Resimse küçült; küçültülemezse orijinali taşı
            mime_code = int(row["mime_type"]) if row["mime_type"] is not None else -1
            resized = None
            if category in RESIZE_CATEGORIES and mime_code in RESIZE_MIMES:
                try:
                    original = await self.conn.minio_get_object("media-quarantine", object_key)
                    resized = await asyncio.to_thread(resize_image, original, mime_code)
                except Exception as exc:
                    log.warning("Resim küçültülemedi, orijinal taşınıyor: asset=%s: %s", asset_id, exc)

            minio = await self.conn.minio
            from minio.commonconfig import CopySource # type: ignore
            if resized is not None:
                await self.conn.minio_put_object(
                    bucket=target_bucket, key=object_key, data=resized,
                    content_type=RESIZE_MIMES[mime_code][1],
                )
            else:
                await asyncio.to_thread(
                    minio.copy_object,
                    target_bucket, object_key,
                    CopySource("media-quarantine", object_key),
                )
            await asyncio.to_thread(
                minio.remove_object, "media-quarantine", object_key,
            )

            # 3) DB: media_assets.minio_bucket + refs.bucket_name (tek transaction)
            target_code = BUCKET_CODE[target_bucket]
            async with pool.acquire() as conn:
                async with conn.transaction():
                    await conn.execute(
                        """
                        UPDATE nolbir_flutter.media_assets
                        SET minio_bucket = $1, updated_at = CURRENT_TIMESTAMP
                        WHERE id = $2
                        """,
                        target_code, asset_id,
                    )
                    await conn.execute(
                        """
                        UPDATE nolbir_flutter.media_asset_storage_refs
                        SET bucket_name = $1
                        WHERE media_asset_id = $2
                        """,
                        target_bucket, asset_id,
                    )
                    if resized is not None:
                        await conn.execute(
                            """
                            UPDATE nolbir_flutter.media_assets
                            SET file_size_bytes = $1 WHERE id = $2
                            """,
                            len(resized), asset_id,
                        )
                        await conn.execute(
                            """
                            UPDATE nolbir_flutter.media_asset_storage_refs
                            SET size_bytes = $1, checksum_sha256 = $2
                            WHERE media_asset_id = $3
                            """,
                            len(resized), hashlib.sha256(resized).hexdigest(), asset_id,
                        )

            self._processed += 1
            log.info("Promote bitti: asset=%s → %s", asset_id, target_bucket)

            # Promote sonrası transcode'a sinyal ver (video ise işlenecek)
            # (Fix 3: media_assets UPDATE artık {0} hedefli; transcode kuyruğuna ayrıca mesaj atmak gerek)
            await self._enqueue_transcode(asset_id)
        except Exception as exc:
            log.error("Promote hatası asset=%s: %s", asset_id, exc)
            self._failed += 1
            raise