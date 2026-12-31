"""
Daha önce yüklenmiş public resimleri bir kez küçültür.
python/ klasöründen çalıştırın:  python resize_existing.py
DİKKAT: orijinallerin üzerine yazar; önce media-public yedeğini alın.
"""
import asyncio
import hashlib
import os
from pathlib import Path

from dotenv import load_dotenv  # type: ignore
from fastapi import FastAPI  # type: ignore

load_dotenv(os.getenv("ENV_PATH") or Path(__file__).resolve().parent.parent / "shared" / ".env")

from db import db_lifespan  # noqa: E402
from workers.image_resize import RESIZE_CATEGORIES, RESIZE_MIMES, resize_image  # noqa: E402


async def main():
    async with db_lifespan(FastAPI()) as conn:
        pool = await conn.pg
        async with pool.acquire() as db:
            rows = await db.fetch(
                """
                SELECT id, minio_object_key, mime_type
                FROM nolbir_flutter.media_assets
                WHERE minio_bucket = 2 AND media_status = 1
                  AND category = ANY($1::int[]) AND mime_type = ANY($2::int[])
                """,
                list(RESIZE_CATEGORIES), list(RESIZE_MIMES),
            )
        for r in rows:
            try:
                data = await conn.minio_get_object("media-public", r["minio_object_key"])
                new = await asyncio.to_thread(resize_image, data, int(r["mime_type"]))
                if new is None:
                    continue
                await conn.minio_put_object(
                    bucket="media-public", key=r["minio_object_key"], data=new,
                    content_type=RESIZE_MIMES[int(r["mime_type"])][1],
                )
                async with pool.acquire() as db:
                    await db.execute(
                        "UPDATE nolbir_flutter.media_assets SET file_size_bytes = $1 WHERE id = $2",
                        len(new), r["id"],
                    )
                    await db.execute(
                        """UPDATE nolbir_flutter.media_asset_storage_refs
                           SET size_bytes = $1, checksum_sha256 = $2 WHERE media_asset_id = $3""",
                        len(new), hashlib.sha256(new).hexdigest(), r["id"],
                    )
                print(f"{r['id']}: {len(data) // 1024} KB -> {len(new) // 1024} KB")
            except Exception as exc:
                print(f"{r['id']}: HATA {exc}")


if __name__ == "__main__":
    asyncio.run(main())