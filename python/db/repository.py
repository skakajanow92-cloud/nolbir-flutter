"""
repository.py — Node.js'teki db_repository.js'in Python karşılığı.

KURAL (Node ile birebir):
  - Her okuma ve güncelleme, aksi açıkça belirtilmedikçe silinmiş
    (is_active=false) satırları görmezden gelir.
  - Yazma kapısı: yalnızca `WRITE_WHITELIST` içindeki tablolara izin verilir.
    Analiz, SLA ölçümü, rapor gibi Python'un ürettiği veriler burada.
  - İnsan eliyle yazılan tablolara (users, institutions, listings ...)
    Python YAZMAZ; onlar Node API'sinin işi.
  - Influx/Mongo/Redis/Neo4j için okuma yardımcıları; yazma sadece Influx
    (analitik noktaları) ve Mongo `extra` alanları.
"""
from __future__ import annotations

import json
import re
import time
import uuid
from datetime import datetime, timezone
from typing import Any, Iterable, Optional

import asyncpg
from influxdb_client import Point
from neo4j import RoutingControl

from .connections import Connections

# ---- Güvenlik ----
_IDENT = re.compile(r"[^a-zA-Z0-9_]")
_FLUX_FNS = {"mean", "sum", "min", "max", "last", "first", "count", "median"}
_DURATION = re.compile(r"^-?\d+(ns|us|µs|ms|s|m|h|d|w|mo|y)+$")


def _sanitize(name: str) -> str:
    """SQL identifier'larını güvene al. Boş dönerse hata."""
    if not isinstance(name, str):
        raise ValueError(f"identifier olmalı: {name!r}")
    clean = _IDENT.sub("", name)
    if not clean:
        raise ValueError(f"geçersiz identifier: {name!r}")
    return clean


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


# Python'un YAZABİLECEĞİ tablolar. Node `fn_emit_sync_event` yine tetiklenir,
# yani Python yazdığında Mongo/Neo4j/Redis/Influx sync otomatik olur.
WRITE_WHITELIST: frozenset[str] = frozenset({
    "sla_measurements",                # analiz sonucu
    "analysis_results",                # genel analiz çıktısı
    "iot_telemetry_staging",           # IoT ön-staging (Node sync worker Influx'a taşır)
    "distributor_stock_sync_log",      # dış kaynaktan çekilen stok
    "betting_odds_history",            # scrape edilen oran
    "currency_exchange_rates",         # dış kaynaktan kur
})


class Repository:
    def __init__(self, conn: Connections) -> None:
        self._c = conn

    # ==================================================================
    # 1) POSTGRESQL — soft-delete okuma, whitelist'li yazma
    # ==================================================================

    def _build_where(
        self, where: dict[str, Any], param_offset: int = 0, include_deleted: bool = False
    ) -> tuple[str, list[Any]]:
        w = dict(where)
        if not include_deleted and "is_active" not in w:
            w["is_active"] = True
        if not w:
            return "", []
        cols = list(w.keys())
        clauses = [f'"{_sanitize(k)}" = ${i + 1 + param_offset}' for i, k in enumerate(cols)]
        return "WHERE " + " AND ".join(clauses), list(w.values())

    # -------- okuma --------
    async def pg_find_by_id(
        self, table: str, pk: Any, id_column: str = "id", *, include_deleted: bool = False
    ) -> Optional[dict]:
        t, col = _sanitize(table), _sanitize(id_column)
        sql = f'SELECT * FROM "{t}" WHERE "{col}" = $1'
        if not include_deleted:
            sql += ' AND "is_active" = true'
        sql += " LIMIT 1"
        async with (await self._c.pg).acquire() as conn:
            row = await conn.fetchrow(sql, pk)
        return dict(row) if row else None

    async def pg_find_one(
        self, table: str, where: dict[str, Any], *, include_deleted: bool = False
    ) -> Optional[dict]:
        t = _sanitize(table)
        clause, vals = self._build_where(where, include_deleted=include_deleted)
        async with (await self._c.pg).acquire() as conn:
            row = await conn.fetchrow(f'SELECT * FROM "{t}" {clause} LIMIT 1', *vals)
        return dict(row) if row else None

    async def pg_find_many(
        self,
        table: str,
        where: dict[str, Any] | None = None,
        *,
        limit: int = 50,
        offset: int = 0,
        order_by: str | None = None,
        order_dir: str = "DESC",
        include_deleted: bool = False,
    ) -> list[dict]:
        t = _sanitize(table)
        clause, vals = self._build_where(where or {}, include_deleted=include_deleted)
        sql = f'SELECT * FROM "{t}" {clause}'
        if order_by:
            direction = "ASC" if order_dir.upper() == "ASC" else "DESC"
            sql += f' ORDER BY "{_sanitize(order_by)}" {direction}'
        limit = max(1, min(10_000, int(limit)))
        offset = max(0, int(offset))
        sql += f" LIMIT {limit} OFFSET {offset}"
        async with (await self._c.pg).acquire() as conn:
            rows = await conn.fetch(sql, *vals)
        return [dict(r) for r in rows]

    async def pg_count(
        self, table: str, where: dict[str, Any] | None = None, *, include_deleted: bool = False
    ) -> int:
        t = _sanitize(table)
        clause, vals = self._build_where(where or {}, include_deleted=include_deleted)
        async with (await self._c.pg).acquire() as conn:
            return int(await conn.fetchval(f'SELECT COUNT(*) FROM "{t}" {clause}', *vals))

    # -------- yazma (whitelist) --------
    def _ensure_writable(self, table: str) -> None:
        if table not in WRITE_WHITELIST:
            raise PermissionError(
                f"'{table}' Python tarafından yazılamaz. Node API'sini kullan."
            )

    async def pg_insert(self, table: str, data: dict[str, Any]) -> dict:
        self._ensure_writable(table)
        t = _sanitize(table)
        keys = list(data.keys())
        cols = ", ".join(f'"{_sanitize(k)}"' for k in keys)
        ph = ", ".join(f"${i + 1}" for i in range(len(keys)))
        async with (await self._c.pg).acquire() as conn:
            row = await conn.fetchrow(
                f'INSERT INTO "{t}" ({cols}) VALUES ({ph}) RETURNING *', *data.values()
            )
        return dict(row)

    async def pg_execute(self, sql: str, *args: Any) -> str:
        """Whitelist dışı serbest SQL için DEĞİL; iç çağrılar için."""
        async with (await self._c.pg).acquire() as conn:
            return await conn.execute(sql, *args)

    # ==================================================================
    # 2) MONGODB — okuma (soft-delete simetrik) + extra alan yazımı
    # ==================================================================
    async def mongo_find(
        self,
        collection: str,
        filter: dict[str, Any] | None = None,
        *,
        limit: int = 50,
        skip: int = 0,
        sort: dict[str, int] | None = None,
        include_deleted: bool = False,
    ) -> list[dict]:
        db = (await self._c.mongo)[self._mongo_db_name()]
        f = dict(filter or {})
        if not include_deleted and "is_active" not in f:
            f["is_active"] = True
        cur = db[collection].find(f)
        if sort:
            cur = cur.sort(list(sort.items()))
        cur = cur.skip(max(0, skip)).limit(max(1, min(500, limit)))
        return [self._plain(doc) async for doc in cur]

    async def mongo_find_one(
        self, collection: str, filter: dict[str, Any], *, include_deleted: bool = False
    ) -> Optional[dict]:
        docs = await self.mongo_find(
            collection, filter, limit=1, include_deleted=include_deleted
        )
        return docs[0] if docs else None

    async def mongo_write_extra(
        self, collection: str, filter: dict[str, Any], fields: dict[str, Any],
        allowed: set[str],
    ) -> int:
        """collections.json'daki `extra` alanlarına yazmak için."""
        bad = set(fields) - allowed
        if bad:
            raise PermissionError(f"extra olmayan alanlar: {bad}")
        db = (await self._c.mongo)[self._mongo_db_name()]
        r = await db[collection].update_one(filter, {"$set": fields})
        return r.matched_count

    @staticmethod
    def _mongo_db_name() -> str:
        # MONGO_URI içinden db adı çekilir: mongodb://host:27017/nolbir?authSource=...
        uri = os.environ["MONGO_URI"]
        m = re.search(r"/([a-zA-Z0-9_\-]+)(?:\?|$)", uri.split("//", 1)[1])
        if not m:
            raise RuntimeError("MONGO_URI içinde veritabanı adı yok")
        return m.group(1)

    # ==================================================================
    # 3) REDIS — sadece okuma (analiz cache'i okuyabilir)
    # ==================================================================
    async def redis_get(self, key: str) -> Any:
        raw = await (await self._c.redis).get(key)
        if raw is None:
            return None
        try:
            return json.loads(raw)
        except (ValueError, TypeError):
            return raw

    async def redis_hgetall(self, key: str) -> dict[str, Any]:
        h = await (await self._c.redis).hgetall(key)
        return {k: (json.loads(v) if _looks_json(v) else v) for k, v in h.items()}

    # ==================================================================
    # 4) INFLUXDB — okuma + analitik yazma
    # ==================================================================
    async def influx_query(self, flux: str) -> list[dict]:
        client = await self._c.influx
        tables = await client.query_api().query(flux)
        rows: list[dict] = []
        for table in tables:
            for rec in table.records:
                rows.append({**rec.values, "_time": rec.get_time().isoformat()})
        return rows

    async def influx_write_point(self, measurement: str, tags: dict, fields: dict) -> None:
        point = Point(measurement)
        for k, v in tags.items():
            point.tag(k, str(v))
        for k, v in fields.items():
            if isinstance(v, bool):
                point.boolean_field(k, v)
            elif isinstance(v, int):
                point.int_field(k, v)
            elif isinstance(v, float):
                point.float_field(k, v)
            else:
                point.string_field(k, str(v))
        client = await self._c.influx
        await client.write_api().write(
            bucket=os.environ["INFLUX_BUCKET"], org=os.environ["INFLUX_ORG"], record=point
        )

    # ==================================================================
    # 5) NEO4J — salt okunur Cypher (yazma yok, sync Node'da)
    # ==================================================================
    async def neo4j_read(self, cypher: str, params: dict | None = None) -> list[dict]:
        driver = await self._c.neo4j
        async with driver.session(
            database=os.getenv("NEO4J_DATABASE", "neo4j"),
            default_access_mode=RoutingControl.READ,
        ) as session:
            result = await session.run(cypher, params or {})
            records = await result.data()
        return records

    # ==================================================================
    # 6) MINIO — karantina akışına uyan yardımcılar
    # ==================================================================
    async def minio_get_object(self, bucket: str, key: str) -> bytes:
        client = await self._c.minio
        def _read():
            resp = client.get_object(bucket, key)
            try:
                return resp.read()
            finally:
                resp.close()
                resp.release_conn()
        return await asyncio.to_thread(_read)

    async def minio_stat(self, bucket: str, key: str) -> dict:
        client = await self._c.minio
        st = await asyncio.to_thread(client.stat_object, bucket, key)
        return {"size": st.size, "etag": st.etag, "content_type": st.content_type}

    # ==================================================================
    # yardımcılar
    # ==================================================================
    @staticmethod
    def _plain(doc: dict) -> dict:
        from bson import ObjectId
        from bson.decimal128 import Decimal128
        from datetime import datetime as _dt

        def conv(v: Any) -> Any:
            if isinstance(v, ObjectId):
                return str(v)
            if isinstance(v, Decimal128):
                return str(v)
            if isinstance(v, _dt):
                return v.isoformat()
            if isinstance(v, dict):
                return {k: conv(x) for k, x in v.items()}
            if isinstance(v, list):
                return [conv(x) for x in v]
            return v
        return conv(doc)


def _looks_json(s: str) -> bool:
    s = s.strip()
    return s.startswith(("{", "[", '"')) or s in ("true", "false", "null")


# FastAPI lifespan'ında kullanılacak tek nesne
_repo_singleton: Optional[Repository] = None


def get_repository(conn: Connections) -> Repository:
    global _repo_singleton
    if _repo_singleton is None:
        _repo_singleton = Repository(conn)
    return _repo_singleton