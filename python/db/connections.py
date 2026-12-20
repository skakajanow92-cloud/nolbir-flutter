"""
connections.py — Python tarafı için tek noktadan veritabanı bağlantıları.

İLKE
  - Şema kurulumu, migration, trigger, sync worker'lar Node.js tarafında.
  - Python yalnızca OKUR; yazma yalnızca `WriteGate` içindeki whitelist'teki
    tablolara (analiz sonuçları gibi) izinlidir.
  - Her bağlantı lazy açılır, ilk kullanımda oluşturulur; @asynccontextmanager
    ömrü FastAPI lifespan'ı ile eşleşir.
  - Sağlık kontrolü: her birinin ping'i var.
"""
from __future__ import annotations

import asyncio
import logging
import os
from contextlib import asynccontextmanager
from typing import Optional

import asyncpg # type: ignore
from redis.asyncio import Redis, from_url as redis_from_url # type: ignore
from pymongo import AsyncMongoClient # type: ignore
from neo4j import AsyncGraphDatabase, AsyncDriver # type: ignore
from influxdb_client.client.influxdb_client_async import InfluxDBClientAsync # type: ignore
from minio import Minio # type: ignore

log = logging.getLogger("nolbir.db")


class Connections:
    """Tüm veritabanı bağlantılarını tek noktadan tutar."""

    def __init__(self) -> None:
        self._pg: Optional[asyncpg.Pool] = None
        self._mongo: Optional[AsyncMongoClient] = None
        self._redis: Optional[Redis] = None
        self._neo4j: Optional[AsyncDriver] = None
        self._influx: Optional[InfluxDBClientAsync] = None
        self._minio: Optional[Minio] = None
        self._lock = asyncio.Lock()

    # -------- lazy erişimciler --------
    @property
    async def pg(self) -> asyncpg.Pool:
        if self._pg is None:
            async with self._lock:
                if self._pg is None:
                    self._pg = await asyncpg.create_pool(
                        dsn=os.environ["POSTGRES_URI"],
                        min_size=int(os.getenv("PG_MIN_POOL", "2")),
                        max_size=int(os.getenv("PG_MAX_POOL", "10")),
                        command_timeout=30,
                    )
                    log.info("pg: havuz açıldı")
        return self._pg

    @property
    async def mongo(self) -> AsyncMongoClient:
        if self._mongo is None:
            async with self._lock:
                if self._mongo is None:
                    self._mongo = AsyncMongoClient(os.environ["MONGO_URI"])
                    await self._mongo.admin.command("ping")
                    log.info("mongo: bağlandı")
        return self._mongo

    @property
    async def redis(self) -> Redis:
        if self._redis is None:
            async with self._lock:
                if self._redis is None:
                    self._redis = redis_from_url(os.environ["REDIS_URL"], decode_responses=True)
                    await self._redis.ping()
                    log.info("redis: bağlandı")
        return self._redis

    @property
    async def neo4j(self) -> AsyncDriver:
        if self._neo4j is None:
            async with self._lock:
                if self._neo4j is None:
                    # Node (neo4j.js) ile uyumlu: NEO4J_URI varsa doğrudan kullan,
                    # yoksa PROTOCOL/HOST/PORT'tan birleştir.
                    uri = os.getenv("NEO4J_URI")
                    if not uri:
                        protocol = os.getenv("NEO4J_PROTOCOL", "bolt")
                        host = os.getenv("NEO4J_HOST", "127.0.0.1")
                        port = os.getenv("NEO4J_PORT", "7687")
                        uri = f"{protocol}://{host}:{port}"
                    # Kullanıcı adı: NEO4J_USERNAME (Node) veya NEO4J_USER (fallback)
                    user = os.getenv("NEO4J_USERNAME") or os.getenv("NEO4J_USER") or "neo4j"
                    password = os.environ["NEO4J_PASSWORD"]
                    self._neo4j = AsyncGraphDatabase.driver(uri, auth=(user, password))
                    await self._neo4j.verify_connectivity()
                    log.info("neo4j: bağlandı (%s)", uri)
        return self._neo4j

    @property
    async def influx(self) -> InfluxDBClientAsync:
        if self._influx is None:
            async with self._lock:
                if self._influx is None:
                    self._influx = InfluxDBClientAsync(
                        url=os.environ["INFLUX_URL"],
                        token=os.environ["INFLUX_TOKEN"],
                        org=os.environ["INFLUX_ORG"],
                    )
                    log.info("influx: istemci hazır")
        return self._influx

    @property
    async def minio(self) -> Minio:
        if self._minio is None:
            async with self._lock:
                if self._minio is None:
                    self._minio = Minio(
                        endpoint=f"{os.environ['MINIO_ENDPOINT']}:{os.environ.get('MINIO_PORT', '9000')}",
                        access_key=os.environ["MINIO_ACCESS_KEY"],
                        secret_key=os.environ["MINIO_SECRET_KEY"],
                        secure=os.getenv("MINIO_USE_SSL", "false").lower() == "true",
                    )
                    # basit erişilebilirlik kontrolü
                    await asyncio.to_thread(self._minio.bucket_exists, "media-quarantine")
                    log.info("minio: bağlandı")
        return self._minio

    # -------- yaşam döngüsü --------
    async def close(self) -> None:
        if self._pg:
            await self._pg.close()
        if self._mongo:
            await self._mongo.close()
        if self._redis:
            await self._redis.aclose()
        if self._neo4j:
            await self._neo4j.close()
        if self._influx:
            await self._influx.close()
        # MinIO istemcisinin kapatılacak soketi yok (HTTP)
        log.info("db: tüm bağlantılar kapatıldı")

    async def health(self) -> dict:
        out: dict = {}
        try:
            async with (await self.pg).acquire() as conn:
                await conn.execute("SELECT 1")
            out["postgres"] = True
        except Exception as e:
            out["postgres"] = f"error: {e}"
        try:
            await (await self.mongo).admin.command("ping")
            out["mongo"] = True
        except Exception as e:
            out["mongo"] = f"error: {e}"
        try:
            await (await self.redis).ping()
            out["redis"] = True
        except Exception as e:
            out["redis"] = f"error: {e}"
        try:
            await (await self.neo4j).verify_connectivity()
            out["neo4j"] = True
        except Exception as e:
            out["neo4j"] = f"error: {e}"
        try:
            await asyncio.to_thread(
                (await self.minio).bucket_exists, "media-quarantine"
            )
            out["minio"] = True
        except Exception as e:
            out["minio"] = f"error: {e}"
        return out

    # -------- MinIO nesne yardımcıları (Repository'den bağımsız) --------
    async def minio_get_object(self, bucket: str, key: str) -> bytes:
        """MinIO'dan nesne indir. Worker'lar doğrudan kullanır."""
        import io
        client = await self.minio

        def _read():
            resp = client.get_object(bucket, key)
            try:
                return resp.read()
            finally:
                resp.close()
                resp.release_conn()

        return await asyncio.to_thread(_read)

    async def minio_put_object(
        self, bucket: str, key: str, data: bytes, content_type: str = "application/octet-stream"
    ) -> None:
        """MinIO'ya nesne yükle."""
        import io
        client = await self.minio
        await asyncio.to_thread(
            client.put_object, bucket, key, io.BytesIO(data), len(data),
            content_type=content_type,
        )

    async def minio_remove_object(self, bucket: str, key: str) -> None:
        """MinIO'dan nesne sil."""
        client = await self.minio
        await asyncio.to_thread(client.remove_object, bucket, key)

    async def minio_copy_object(self, src_bucket: str, src_key: str,
                                dst_bucket: str, dst_key: str) -> None:
        """MinIO'da kopyala (copy → caller delete yapmalı)."""
        from minio.commonconfig import CopySource # type: ignore
        client = await self.minio
        await asyncio.to_thread(
            client.copy_object, dst_bucket, dst_key,
            CopySource(src_bucket, src_key),
        )

# FastAPI lifespan'ına takılacak tek nesne
connections = Connections()


@asynccontextmanager
async def db_lifespan(_app=None):
    try:
        yield connections
    finally:
        await connections.close()