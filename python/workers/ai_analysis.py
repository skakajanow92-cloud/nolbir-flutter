"""
ai_analysis worker: work.ai_analysis kuyruğunu dinler.
- Şimdilik: yalnızca user_profile_photo_verifications.insert işler
- Yüz karşılaştırma: kimlik belgesi ↔ profil fotoğrafı
- Sonuç: ai_match_score, verification_status (PENDING → MATCHED/REJECTED/MANUAL_REVIEW)
"""
import asyncio
import io
import logging
import os
from typing import Optional

from db.connections import Connections

log = logging.getLogger("nolbir.ai")

# media_assets.media_status: 1 = ACTIVE
MEDIA_ACTIVE = 1

# verification_status: 0 PENDING, 1 MATCHED, 2 REJECTED, 3 MANUAL_REVIEW
STATUS_PENDING = 0
STATUS_MATCHED = 1
STATUS_REJECTED = 2
STATUS_MANUAL_REVIEW = 3

# Eşikler (kosinüs benzerliği 0-1)
THRESHOLD_MATCHED = 0.85
THRESHOLD_MANUAL = 0.60

# Lazy-load deepface (ilk çağrıda model indirir)
_deepface = None

def _get_deepface():
    global _deepface
    if _deepface is None:
        from deepface import DeepFace  # type: ignore
        _deepface = DeepFace
    return _deepface


class AIAnalysisWorker:
    def __init__(self, conn: Connections):
        self.conn = conn
        self._processed = 0
        self._failed = 0

    def stats(self) -> dict:
        return {"processed": self._processed, "failed": self._failed}

    async def handle(self, body: dict, headers: dict) -> None:
        """
        Mesaj iki kaynaktan gelebilir:
        1) sync_outbox.payload → user_profile_photo_verifications satırı (INSERT)
        2) Minimal {verification_id} (manual test)
        Her iki durumda da DB'den okuruz.
        """
        verification_id = body.get("id") or body.get("verification_id")
        if not verification_id:
            log.warning("ai_analysis: verification_id eksik, atlandı (body keys: %s)", list(body.keys()))
            return

        # DB'den güncel kaydı oku
        pool = await self.conn.pg
        async with pool.acquire() as conn:
            row = await conn.fetchrow(
                """
                SELECT v.id, v.user_id, v.profile_media_id, v.identity_document_id,
                       v.verification_status, v.ai_match_score
                FROM nolbir_flutter.user_profile_photo_verifications v
                WHERE v.id = $1
                """,
                verification_id,
            )
        if not row:
            log.warning("ai_analysis: kayıt bulunamadı: %s", verification_id)
            return

        if int(row["verification_status"]) != STATUS_PENDING:
            log.info(
                "ai_analysis: kayıt zaten işlenmiş (%s, status=%s)",
                verification_id, row["verification_status"],
            )
            return

        if not row["identity_document_id"]:
            log.warning(
                "ai_analysis: kimlik belgesi yok, MANUAL_REVIEW'a alınıyor: %s",
                verification_id,
            )
            await self._update_status(verification_id, STATUS_MANUAL_REVIEW, None)
            self._processed += 1
            return

        try:
            # 1) Kimlik belgesi media asset ID'sini bul
            async with pool.acquire() as conn:
                doc_row = await conn.fetchrow(
                    """
                    SELECT media_asset_id
                    FROM nolbir_flutter.user_country_documents
                    WHERE id = $1
                    """,
                    row["identity_document_id"],
                )
            if not doc_row or not doc_row["media_asset_id"]:
                log.warning(
                    "ai_analysis: kimlik belgesinin media_asset_id'si yok: doc=%s",
                    row["identity_document_id"],
                )
                await self._update_status(verification_id, STATUS_MANUAL_REVIEW, None)
                self._processed += 1
                return

            identity_asset_id = doc_row["media_asset_id"]
            profile_asset_id = row["profile_media_id"]

            # 2) Her iki asset'in bucket/key'ini al
            async with pool.acquire() as conn:
                assets = await conn.fetch(
                    """
                    SELECT id, minio_bucket, minio_object_key, mime_type
                    FROM nolbir_flutter.media_assets
                    WHERE id = ANY($1::uuid[]) AND media_status = 1
                    """,
                    [identity_asset_id, profile_asset_id],
                )
            asset_by_id = {str(a["id"]): a for a in assets}
            if identity_asset_id not in asset_by_id or str(profile_asset_id) not in asset_by_id:
                log.warning(
                    "ai_analysis: asset'lerden biri ACTIVE değil (identity=%s, profile=%s)",
                    identity_asset_id, profile_asset_id,
                )
                await self._update_status(verification_id, STATUS_MANUAL_REVIEW, None)
                self._processed += 1
                return

            # 3) MinIO'dan indir
            id_asset = asset_by_id[identity_asset_id]
            prof_asset = asset_by_id[str(profile_asset_id)]

            id_bytes = await self._fetch_asset_bytes(
                int(id_asset["minio_bucket"]), id_asset["minio_object_key"]
            )
            prof_bytes = await self._fetch_asset_bytes(
                int(prof_asset["minio_bucket"]), prof_asset["minio_object_key"]
            )

            # 4) Yüz karşılaştırma
            score = await asyncio.to_thread(self._compare_faces, id_bytes, prof_bytes)

            if score is None:
                log.info(
                    "ai_analysis: yüz tespit edilemedi, MANUAL_REVIEW: %s",
                    verification_id,
                )
                await self._update_status(verification_id, STATUS_MANUAL_REVIEW, None)
            else:
                if score >= THRESHOLD_MATCHED:
                    status = STATUS_MATCHED
                elif score >= THRESHOLD_MANUAL:
                    status = STATUS_MANUAL_REVIEW
                else:
                    status = STATUS_REJECTED
                log.info(
                    "ai_analysis: verification=%s score=%.4f → status=%d",
                    verification_id, score, status,
                )
                await self._update_status(verification_id, status, float(score))

            self._processed += 1
        except Exception as exc:
            log.exception("ai_analysis: verification=%s hata: %s", verification_id, exc)
            self._failed += 1
            # Hata durumunda MANUAL_REVIEW'a al (kayıt kaybolmasın)
            await self._update_status(verification_id, STATUS_MANUAL_REVIEW, None)
            raise

    async def _fetch_asset_bytes(self, bucket_code: int, object_key: str) -> bytes:
        bucket_name = {
            0: "media-quarantine",
            1: "media-private",
            2: "media-public",
            3: "media-hls",
            4: "media-thumbnails",
        }.get(bucket_code)
        if not bucket_name:
            raise ValueError(f"Bilinmeyen bucket_code: {bucket_code}")
        return await self.conn.minio_get_object(bucket_name, object_key)

    def _compare_faces(self, id_bytes: bytes, profile_bytes: bytes) -> Optional[float]:
        """
        İki görüntüdeki yüzleri karşılaştır.
        Dönüş: kosinüs benzerliği (0-1) veya None (yüz tespit edilemedi).
        """
        try:
            from deepface import DeepFace  # type: ignore
        except ImportError:
            log.error("ai_analysis: deepface yüklenemedi, fallback yok")
            return None

        try:
            # DeepFace.verify: iki görüntüdeki yüzleri karşılaştırır
            # - model_name: 'VGG-Face' (default), 'Facenet512' daha doğru ama yavaş
            # - distance_metric: 'cosine' (0-1 arası; düşük = benzer)
            # - enforce_detection: True (yüz yoksa hata verir)
            result = DeepFace.verify(
                img1_path=id_bytes,
                img2_path=profile_bytes,
                model_name="VGG-Face",
                distance_metric="cosine",
                enforce_detection=True,
                detector_backend="opencv",   # hafif; retinaface daha doğru ama yavaş
                align=True,
                silent=True,
            )

            # DeepFace döner: {"verified": bool, "distance": float, ...}
            distance = float(result.get("distance", 1.0))

            # Cosine distance → similarity: 1 - distance
            # (0 = aynı, 1 = tamamen farklı)
            similarity = max(0.0, min(1.0, 1.0 - distance))

            # Log
            log.info(
                "ai_analysis: deepface distance=%.4f → similarity=%.4f",
                distance, similarity,
            )
            return similarity
        except Exception as e:
            # DeepFace yüz bulamazsa `ValueError` fırlatır
            msg = str(e)
            if "face could not be detected" in msg.lower() or "no face" in msg.lower():
                log.info("ai_analysis: yüz tespit edilemedi (deepface): %s", msg[:200])
                return None
            log.warning("ai_analysis: deepface hata: %s", msg[:300])
            return None

    async def _update_status(self, verification_id: str, status: int, score: Optional[float]) -> None:
        pool = await self.conn.pg
        async with pool.acquire() as conn:
            if status == STATUS_MATCHED:
                await conn.execute(
                    """
                    UPDATE nolbir_flutter.user_profile_photo_verifications
                    SET verification_status = $1::smallint,
                        ai_match_score = $2::numeric,
                        approved_at = CURRENT_TIMESTAMP
                    WHERE id = $3
                    """,
                    status, score, verification_id,
                )
            else:
                await conn.execute(
                    """
                    UPDATE nolbir_flutter.user_profile_photo_verifications
                    SET verification_status = $1::smallint,
                        ai_match_score = $2::numeric
                    WHERE id = $3
                    """,
                    status, score, verification_id,
                )