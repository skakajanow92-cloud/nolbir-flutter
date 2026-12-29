"""
media_cleanup: Postgres'teki TTL fonksiyonlarını periyodik çağırır.
- fn_expire_media_assets(): expires_at dolu ve süresi geçmiş → soft-delete
- fn_purge_media_assets(): purge_after dolu ve süresi geçmiş → MinIO'dan sil + HARD_DELETED
- fn_expire_social_stories(): 24h dolmuş story'leri EXPIRED yap
"""
import asyncio
import logging
import os
from typing import Any

from db.connections import Connections

log = logging.getLogger("nolbir.media.cleanup")

BUCKET_CODE_TO_NAME = {
    0: "media-quarantine", 1: "media-private", 2: "media-public",
    3: "media-hls", 4: "media-thumbnails",
}


class MediaCleanupScheduler:
    def __init__(self, conn: Connections, interval_seconds: int = 900):
        self.conn = conn
        self.interval = interval_seconds
        self._task: asyncio.Task | None = None
        self._stopping = asyncio.Event()
        self._stats = {"expired": 0, "purged": 0, "stories_expired": 0, "errors": 0}

    async def start(self):
        self._task = asyncio.create_task(self._loop(), name="media_cleanup")
        log.info("Media cleanup scheduler başladı (interval=%ds)", self.interval)

    async def stop(self):
        self._stopping.set()
        if self._task:
            self._task.cancel()
            try:
                await self._task
            except asyncio.CancelledError:
                pass

    def stats(self) -> dict:
        return {**self._stats, "interval_seconds": self.interval}

    async def _loop(self):
        # Başlangıçta 30 sn bekle (DB bağlantısı otursun)
        try:
            return
        except asyncio.TimeoutError:
            pass

        while not self._stopping.is_set():
            try:
                await self._tick()
            except Exception as exc:
                log.exception("cleanup tick hatası: %s", exc)
                self._stats["errors"] += 1

            try:
                await asyncio.wait_for(self._stopping.wait(), timeout=self.interval)
                return
            except asyncio.TimeoutError:
                pass

    async def _tick(self):
        pool = await self.conn.pg
        async with pool.acquire() as conn:
            # 1) Expire (TTL dolmuş soft-delete)
            n_expired = await conn.fetchval(
                "SELECT nolbir_flutter.fn_expire_media_assets(1000)"
            )
            if n_expired:
                log.info("TTL: %d medya soft-delete edildi", n_expired)
                self._stats["expired"] += int(n_expired or 0)

            # 2) Purge (soft-delete'ten 30 gün sonra → HARD_DELETE + MinIO sil)
            rows = await conn.fetch(
                """
                SELECT o_media_asset_id, o_bucket_code, o_object_key, o_thumbnail_key
                FROM nolbir_flutter.fn_purge_media_assets(500)
                """
            )
            if rows:
                log.info("Purge: %d medya hard-delete ediliyor", len(rows))
                minio = await self.conn.minio
                for r in rows:
                    try:
                        objs = await asyncio.to_thread(lambda: list(minio.list_objects(
                            "media-hls", prefix=f"{r['o_media_asset_id']}/", recursive=True)))
                        for o in objs:
                            await asyncio.to_thread(minio.remove_object, "media-hls", o.object_name)
                        bucket = BUCKET_CODE_TO_NAME.get(int(r["o_bucket_code"]))
                        if bucket:
                            await asyncio.to_thread(
                                minio.remove_object, bucket, r["o_object_key"],
                            )
                        if r["o_thumbnail_key"]:
                            await asyncio.to_thread(
                                minio.remove_object, "media-thumbnails", r["o_thumbnail_key"],
                            )
                    except Exception as exc:
                        log.warning("MinIO silme hatası asset=%s: %s", r["o_media_asset_id"], exc)
                self._stats["purged"] += len(rows)

            # 3) Story expire
            n_stories = await conn.fetchval(
                "SELECT nolbir_flutter.fn_expire_social_stories(500)"
            )
            if n_stories:
                log.info("Story expire: %d story EXPIRED", n_stories)
                self._stats["stories_expired"] += int(n_stories or 0)