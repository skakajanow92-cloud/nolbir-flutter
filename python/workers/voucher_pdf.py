# python/workers/voucher_pdf.py
"""
voucher_pdf worker: work.voucher_pdf kuyruğunu dinler.
- voucher_batches.onaylanınca → PDF üretir → MinIO'ya yükler
- voucher_batches.pdf_object_key + pdf_generated_at günceller
- PDF: media-private/vouchers/batch_<id>.pdf
"""
import asyncio
import logging
from typing import Any

from db.connections import Connections
from pdf_utils import generate_voucher_pdf

log = logging.getLogger("nolbir.voucher.pdf.worker")


class VoucherPdfWorker:
    def __init__(self, conn: Connections):
        self.conn = conn
        self._processed = 0
        self._failed = 0

    def stats(self) -> dict:
        return {"processed": self._processed, "failed": self._failed}

    async def handle(self, body: dict, headers: dict) -> None:
        """
        Mesaj: { batch_id: <int> }
        veya sync_outbox.payload: { id: <voucher_batches.id>, ... }
        """
        batch_id = body.get("batch_id") or body.get("id")
        if not batch_id:
            raise ValueError(
                f"voucher_pdf: batch_id eksik (body keys: {list(body.keys())})"
            )

        log.info("voucher_pdf: batch=%s işleniyor", batch_id)

        pool = await self.conn.pg
        async with pool.acquire() as conn:
            vb = await conn.fetchrow(
                """
                SELECT id, issuer_institution_id, reserve_real_world_account_id,
                       voucher_count, total_amount, currency, batch_status,
                       pdf_object_key
                  FROM nolbir_flutter.voucher_batches
                 WHERE id = $1::int
                """,
                int(batch_id),
            )
        if not vb:
            log.warning("voucher_pdf: batch bulunamadı: %s", batch_id)
            return

        if int(vb["batch_status"]) != 1:
            log.info("voucher_pdf: batch onaylı değil (status=%s), atlanıyor: %s",
                     vb["batch_status"], batch_id)
            return

        # Idempotency: zaten PDF var mı?
        if vb["pdf_object_key"]:
            log.info("voucher_pdf: batch=%s için PDF zaten var (%s), atlanıyor",
                     batch_id, vb["pdf_object_key"])
            return

        # Kuponları al
        async with pool.acquire() as conn:
            vouchers = await conn.fetch(
                """
                SELECT id, hash_code, amount, currency, expiry_date
                  FROM nolbir_flutter.vouchers
                 WHERE batch_id = $1::int
                 ORDER BY id
                """,
                int(batch_id),
            )

        if not vouchers:
            log.warning("voucher_pdf: batch=%s için kupon yok, atlanıyor", batch_id)
            return

        # PDF üret (CPU-bound → thread pool)
        try:
            pdf_bytes = await asyncio.to_thread(
                generate_voucher_pdf,
                batch_id=int(batch_id),
                vouchers=[dict(v) for v in vouchers],
                currency=int(vb["currency"]),
                total_amount=float(vb["total_amount"]),
                voucher_count=int(vb["voucher_count"]),
            )
        except Exception as exc:
            log.exception("voucher_pdf: PDF üretim hatası (batch=%s): %s", batch_id, exc)
            self._failed += 1
            raise

        # MinIO'ya yükle
        object_key = f"vouchers/batch_{int(batch_id)}.pdf"
        try:
            await self.conn.minio_put_object(
                bucket="media-private",
                key=object_key,
                data=pdf_bytes,
                content_type="application/pdf",
            )
        except Exception as exc:
            log.exception("voucher_pdf: MinIO yükleme hatası (batch=%s): %s", batch_id, exc)
            self._failed += 1
            raise

        # DB güncelle
        async with pool.acquire() as conn:
            await conn.execute(
                """
                UPDATE nolbir_flutter.voucher_batches
                   SET pdf_object_key = $1,
                       pdf_generated_at = CURRENT_TIMESTAMP
                 WHERE id = $2::int
                """,
                object_key, int(batch_id),
            )

        self._processed += 1
        log.info(
            "voucher_pdf bitti: batch=%s → %s (%d bytes, %d kupon)",
            batch_id, object_key, len(pdf_bytes), len(vouchers),
        )