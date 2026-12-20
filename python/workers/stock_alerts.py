# python/workers/stock_alerts.py
"""
stock_alerts: periyodik stok uyarı cron'u.
- Düşük stoklu ürünler (available < min_stock_alert)
- Süresi yaklaşan lotlar (expiry_date < now + 30 gün)
- Bekleyen stok rezervasyonları (expires_at < now)
"""
import asyncio
import logging
from datetime import datetime, timezone

from db.connections import Connections

log = logging.getLogger("nolbir.stock.alerts")


class StockAlertsScheduler:
    def __init__(self, conn: Connections, interval_seconds: int = 3600):
        self.conn = conn
        self.interval = interval_seconds
        self._task: asyncio.Task | None = None
        self._stopping = asyncio.Event()
        self._stats = {"low_stock_checked": 0, "expiring_lots": 0, "expired_reservations": 0}

    async def start(self):
        self._task = asyncio.create_task(self._loop(), name="stock_alerts")
        log.info("Stock alerts scheduler başladı (interval=%ds)", self.interval)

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
        # Başlangıçta 60 sn bekle
        try:
            await asyncio.wait_for(self._stopping.wait(), timeout=60)
            return
        except asyncio.TimeoutError:
            pass

        while not self._stopping.is_set():
            try:
                await self._tick()
            except Exception as exc:
                log.exception("stock_alerts tick hatası: %s", exc)

            try:
                await asyncio.wait_for(self._stopping.wait(), timeout=self.interval)
                return
            except asyncio.TimeoutError:
                pass

    async def _tick(self):
        pool = await self.conn.pg
        async with pool.acquire() as conn:
            # 1) Süresi dolmuş rezervasyonları serbest bırak
            n = await conn.fetchval(
                """
                WITH expired AS (
                    SELECT id FROM nolbir_flutter.stock_reservations
                     WHERE reservation_status = 0
                       AND expires_at IS NOT NULL
                       AND expires_at < CURRENT_TIMESTAMP
                     FOR UPDATE SKIP LOCKED
                )
                UPDATE nolbir_flutter.stock_reservations sr
                   SET reservation_status = 1,
                       resolved_at = CURRENT_TIMESTAMP
                  FROM expired
                 WHERE sr.id = expired.id
                RETURNING sr.id
                """
            )
            if n:
                log.info("Süresi dolmuş rezervasyonlar serbest bırakıldı: %d", n)
                self._stats["expired_reservations"] += int(n or 0)

            # 2) Düşük stok uyarısı (available < 5) — sadece log
            low = await conn.fetch(
                """
                SELECT lbs.institution_id, lbs.listing_id, lbs.branch_id,
                       l.listing_title, b.branch_name,
                       (lbs.stock_quantity - lbs.reserved_quantity - lbs.wip_quantity - lbs.qc_hold_quantity - lbs.damaged_quantity) AS available
                  FROM nolbir_flutter.listing_branch_stock lbs
                  JOIN nolbir_flutter.listings l ON l.id = lbs.listing_id
                  JOIN nolbir_flutter.institution_branches b ON b.id = lbs.branch_id
                 WHERE (lbs.stock_quantity - lbs.reserved_quantity - lbs.wip_quantity - lbs.qc_hold_quantity - lbs.damaged_quantity) < 5
                   AND lbs.stock_quantity > 0
                 LIMIT 50
                """
            )
            if low:
                log.warning("Düşük stoklu %d kalem var (ilk 5):", len(low))
                for row in low[:5]:
                    log.warning(
                        "  - %s / %s: available=%d",
                        row["listing_title"], row["branch_name"], row["available"]
                    )
                self._stats["low_stock_checked"] += len(low)

            # 3) Yakında süresi dolacak lotlar (30 gün)
            expiring = await conn.fetch(
                """
                SELECT institution_id, listing_id, branch_id, lot_no, expiry_date, stock_quantity
                  FROM nolbir_flutter.listing_branch_stock
                 WHERE expiry_date IS NOT NULL
                   AND expiry_date <= CURRENT_DATE + INTERVAL '30 days'
                   AND expiry_date >= CURRENT_DATE
                   AND stock_quantity > 0
                 LIMIT 50
                """
            )
            if expiring:
                log.info("30 gün içinde süresi dolacak %d lot var", len(expiring))
                self._stats["expiring_lots"] += len(expiring)