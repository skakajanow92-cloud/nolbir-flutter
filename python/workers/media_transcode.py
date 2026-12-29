"""
media_transcode worker: work.media_transcode kuyruğunu dinler.
- Video dosyalarını HLS segmentlerine böler
- Thumbnail üretir
- media-hls ve media-thumbnails bucket'larına yükler
- media_assets.transcoding_status, segment_count, segment_duration_seconds,
  duration_seconds, thumbnail_object_key günceller

ffmpeg subprocess ile çağrılır; ana event loop bloklanmaz.
"""
import asyncio
import json
import logging
import math
import os
import re
import shutil
import tempfile
from pathlib import Path
from typing import Any

import aio_pika  # type: ignore

from db.connections import Connections

log = logging.getLogger("nolbir.media.transcode")

FFMPEG = os.getenv("FFMPEG_BIN", "ffmpeg")
FFPROBE = os.getenv("FFPROBE_BIN", "ffprobe")
HLS_SEGMENT_SECONDS = int(os.getenv("HLS_SEGMENT_SECONDS", "6"))
TRANSCODE_TIMEOUT = int(os.getenv("TRANSCODE_TIMEOUT", "600"))  # 10 dk

# Ses standartlaştırma (EBU R128 / loudnorm)
LOUDNESS_I = float(os.getenv("LOUDNESS_I", "-14"))      # hedef LUFS
LOUDNESS_TP = float(os.getenv("LOUDNESS_TP", "-1.5"))   # tepe sınırı (dBTP)
LOUDNESS_LRA = float(os.getenv("LOUDNESS_LRA", "11"))   # dinamik aralık

# media_assets.transcoding_status kodları
TC_PENDING = 0
TC_PROCESSING = 1
TC_DONE = 2
TC_FAILED = 3
TC_NOT_REQUIRED = 4

# video/mp4 = 3, video/webm = 7
VIDEO_MIME_CODES = {3, 7}


class MediaTranscodeWorker:
    def __init__(self, conn: Connections):
        self.conn = conn
        self._processed = 0
        self._failed = 0

    def stats(self) -> dict:
        return {"processed": self._processed, "failed": self._failed}

    async def handle(self, body: dict, headers: dict) -> None:
        # Mesaj sync_outbox payload'ı veya minimal {asset_id} olabilir. DB tek doğruluk.
        asset_id = body.get("id") or body.get("asset_id")
        if not asset_id:
            raise ValueError(
                f"media_transcode: asset_id eksik (body keys: {list(body.keys())})"
            )

        pool = await self.conn.pg
        async with pool.acquire() as conn:
            row = await conn.fetchrow(
                """
                SELECT id, mime_type, minio_bucket, minio_object_key,
                    media_status, transcoding_status, thumbnail_object_key
                FROM nolbir_flutter.media_assets
                WHERE id = $1
                """,
                asset_id,
            )
        if not row:
            log.warning("Transcode: asset bulunamadı: %s", asset_id)
            return
        has_manual_thumbnail = bool(row["thumbnail_object_key"])
        mime_code = row["mime_type"]
        bucket_code = row["minio_bucket"]
        object_key = row["minio_object_key"]
        media_status = row["media_status"]
        transcoding_status = row["transcoding_status"]

        # Video değilse hemen 'not required' yaz
        if int(mime_code or 0) not in VIDEO_MIME_CODES:
            log.info("Transcode atlandı (video değil): asset=%s mime=%s", asset_id, mime_code)
            await self._update(asset_id, transcoding_status=TC_NOT_REQUIRED)
            return

        # Sadece ACTIVE (media_status=1) videoları işle
        if int(media_status or 0) != 1:
            log.info("Transcode atlandı (henüz scan tamamlanmadı): asset=%s status=%s",
                     asset_id, media_status)
            return

        # IDEMPOTENCY: yalnızca PENDING(0) veya FAILED(3) ise işle.
        # PROCESSING(1)/DONE(2)/NOT_REQUIRED(4) ise atla → kendi outbox UPDATE'ini tetikleyip
        # sonsuz döngüye girmeyi önle.
        tc = int(transcoding_status or 0) if transcoding_status is not None else 0
        if tc not in (TC_PENDING, TC_FAILED):
            log.info("Transcode atlandı (zaten işlendi/işleniyor): asset=%s tc=%d", asset_id, tc)
            return

        bucket_name = {
            0: "media-quarantine", 1: "media-private", 2: "media-public",
            3: "media-hls", 4: "media-thumbnails",
        }.get(int(bucket_code or 0))
        if not bucket_name:
            raise ValueError(f"media_transcode: bilinmeyen bucket_code={bucket_code}")

        log.info("Transcode başlıyor: asset=%s bucket=%s key=%s", asset_id, bucket_name, object_key)
        await self._update(asset_id, transcoding_status=TC_PROCESSING)

        try:
            # 1) Geçici dizin
            tmpdir = Path(tempfile.mkdtemp(prefix=f"transcode_{asset_id}_"))
            try:
                input_path = tmpdir / "input"
                # 2) MinIO'dan indir
                data = await self.conn.minio_get_object(bucket_name, object_key)
                input_path.write_bytes(data)

                # 3) ffprobe ile süre
                duration = await self._probe_duration(input_path)

                # 3b) Ses seviyesini ölç (ses yoksa veya sessizse None)
                audio_filter = await self._build_loudnorm_filter(input_path)

                # 4) HLS'e çevir (ffmpeg subprocess)
                hls_dir = tmpdir / "hls"
                hls_dir.mkdir()
                master_playlist = hls_dir / "master.m3u8"
                await self._run_ffmpeg_hls(input_path, master_playlist, hls_dir, audio_filter)

                # 5) Thumbnail üret (manuel thumbnail varsa atla)
                thumbnail_path = tmpdir / "thumbnail.jpg"
                if not has_manual_thumbnail:
                    await self._run_ffmpeg_thumbnail(input_path, thumbnail_path)

                # 6) media-hls'e yükle
                segment_count = 0
                for f in sorted(hls_dir.iterdir()):
                    key = f"{asset_id}/{f.name}"
                    await self._minio_put("media-hls", key, f.read_bytes())
                    if f.suffix == ".ts":
                        segment_count += 1

                # 7) Thumbnail'ı media-thumbnails'e yükle (manuel varsa atla)
                thumbnail_key = None
                if not has_manual_thumbnail and thumbnail_path.exists():
                    thumbnail_key = f"{asset_id}/{asset_id}.jpg"
                    await self._minio_put("media-thumbnails", thumbnail_key, thumbnail_path.read_bytes())
               
                # 8) DB güncelle
                update_kwargs = dict(
                    transcoding_status=TC_DONE,
                    segment_count=segment_count,
                    segment_duration_seconds=HLS_SEGMENT_SECONDS,
                    duration_seconds=duration,
                )
                if thumbnail_key is not None:
                    update_kwargs["thumbnail_object_key"] = thumbnail_key
                await self._update(asset_id, **update_kwargs)

                self._processed += 1
                log.info(
                    "Transcode bitti: asset=%s segments=%d duration=%.2fs",
                    asset_id, segment_count, duration,
                )
            finally:
                shutil.rmtree(tmpdir, ignore_errors=True)
        except Exception as exc:
            log.error("Transcode hatası asset=%s: %s", asset_id, exc)
            await self._update(asset_id, transcoding_status=TC_FAILED, transcode_error=str(exc)[:500])
            self._failed += 1
            raise

    async def _probe_duration(self, input_path: Path) -> float:
        """ffprobe ile süre (saniye)."""
        proc = await asyncio.create_subprocess_exec(
            FFPROBE, "-v", "error", "-show_entries", "format=duration",
            "-of", "default=noprint_wrappers=1:nokey=1", str(input_path),
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )
        stdout, stderr = await proc.communicate()
        if proc.returncode != 0:
            raise RuntimeError(f"ffprobe başarısız: {stderr.decode()[:200]}")
        try:
            return float(stdout.decode().strip())
        except ValueError:
            return 0.0

    async def _build_loudnorm_filter(self, input_path: Path) -> str | None:
        """
        1. geçiş: sesi ölçer, 2. geçişte kullanılacak loudnorm filtresini döner.
        Ses akışı yoksa veya tamamen sessizse None döner (filtre uygulanmaz).
        """
        target = f"loudnorm=I={LOUDNESS_I}:TP={LOUDNESS_TP}:LRA={LOUDNESS_LRA}"
        proc = await asyncio.create_subprocess_exec(
            FFMPEG, "-hide_banner", "-nostats", "-i", str(input_path),
            "-map", "0:a:0?", "-vn", "-sn", "-dn",
            "-af", f"{target}:print_format=json",
            "-f", "null", "-",
            stdout=asyncio.subprocess.DEVNULL,
            stderr=asyncio.subprocess.PIPE,
        )
        try:
            _, stderr = await asyncio.wait_for(proc.communicate(), timeout=TRANSCODE_TIMEOUT)
        except asyncio.TimeoutError:
            proc.kill()
            await proc.wait()
            raise RuntimeError("ses ölçümü zaman aşımı")

        match = re.search(r'\{[^{}]*"input_i"[^{}]*\}', stderr.decode(errors="replace"))
        if not match:
            log.info("Ses ölçülemedi (ses akışı olmayabilir): %s", input_path)
            return None

        m = json.loads(match.group(0))
        keys = ("input_i", "input_tp", "input_lra", "input_thresh", "target_offset")
        if not all(math.isfinite(float(m[k])) for k in keys):
            log.info("Ses sessiz, standartlaştırma atlandı: %s", input_path)
            return None

        log.info("Ses ölçümü: %s LUFS → hedef %s LUFS", m["input_i"], LOUDNESS_I)
        return (
            f"{target}"
            f":measured_I={m['input_i']}:measured_TP={m['input_tp']}"
            f":measured_LRA={m['input_lra']}:measured_thresh={m['input_thresh']}"
            f":offset={m['target_offset']}:linear=true"
        )

    async def _run_ffmpeg_hls(
        self, input_path: Path, master_path: Path, out_dir: Path,
        audio_filter: str | None = None,
    ) -> None:
        """
        HLS segmentasyonu:
        - 720p (max) ve 480p (max) iki varyant
        - 6 saniyelik segmentler
        - Master playlist + alt playlist'ler
        Basitleştirme: tek varyant (720p). İleride çoklu-bitrate eklenebilir.
        """
        playlist = out_dir / "index.m3u8"
        cmd = [
            FFMPEG, "-y", "-i", str(input_path),
            "-c:v", "libx264", "-preset", "fast", "-crf", "23",
            "-c:a", "aac", "-b:a", "128k",
            # loudnorm içeride 192 kHz'e çıkar; -ar 48000 ile geri indirilir
            *(["-af", audio_filter, "-ar", "48000"] if audio_filter else []),
            "-vf", "scale='min(1280,iw)':-2",  # 720p max
            "-hls_time", str(HLS_SEGMENT_SECONDS),
            "-hls_list_size", "0",
            "-hls_segment_filename", str(out_dir / "segment_%05d.ts"),
            "-f", "hls", str(playlist),
        ]
        proc = await asyncio.create_subprocess_exec(
            *cmd,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )
        try:
            stdout, stderr = await asyncio.wait_for(proc.communicate(), timeout=TRANSCODE_TIMEOUT)
        except asyncio.TimeoutError:
            proc.kill()
            raise RuntimeError(f"ffmpeg {TRANSCODE_TIMEOUT}s içinde bitmedi")
        if proc.returncode != 0:
            raise RuntimeError(f"ffmpeg HLS başarısız: {stderr.decode()[:300]}")

        # master.m3u8 → index.m3u8'e referans (tek varyant)
        # Aslında master'a gerek yok; player doğrudan index.m3u8 oynatır.
        # Ama biz yine de master yazalım (ileride çoklu-bitrate için hazır).
        master_content = f"#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1500000,RESOLUTION=1280x720\nindex.m3u8\n"
        master_path.write_text(master_content, encoding="utf-8")

    async def _run_ffmpeg_thumbnail(self, input_path: Path, out_path: Path) -> None:
        """İlk saniyeden JPEG thumbnail."""
        cmd = [
            FFMPEG, "-y", "-i", str(input_path),
            "-ss", "00:00:01", "-vframes", "1",
            "-vf", "scale='min(640,iw)':-2",
            "-q:v", "3", str(out_path),
        ]
        proc = await asyncio.create_subprocess_exec(
            *cmd,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )
        try:
            stdout, stderr = await asyncio.wait_for(proc.communicate(), timeout=60)
        except asyncio.TimeoutError:
            proc.kill()
            raise RuntimeError("thumbnail üretimi zaman aşımı")
        if proc.returncode != 0:
            raise RuntimeError(f"thumbnail başarısız: {stderr.decode()[:200]}")

    async def _minio_put(self, bucket: str, key: str, data: bytes) -> None:
        minio = await self.conn.minio
        import io
        await asyncio.to_thread(
            minio.put_object, bucket, key, io.BytesIO(data), len(data),
            content_type={".m3u8": "application/vnd.apple.mpegurl", ".ts": "video/mp2t",
                ".jpg": "image/jpeg"}.get(Path(key).suffix, "application/octet-stream"),
        )

    async def _update(
        self,
        asset_id: str,
        *,
        transcoding_status: int | None = None,
        segment_count: int | None = None,
        segment_duration_seconds: int | None = None,
        duration_seconds: float | None = None,
        thumbnail_object_key: str | None = None,
        transcode_error: str | None = None,
    ) -> None:
        fields = ["updated_at = CURRENT_TIMESTAMP"]
        values: list[Any] = []
        i = 1

        if transcoding_status is not None:
            fields.append(f"transcoding_status = ${i}::smallint")
            values.append(transcoding_status); i += 1
        if segment_count is not None:
            fields.append(f"segment_count = ${i}::integer")
            values.append(segment_count); i += 1
        if segment_duration_seconds is not None:
            fields.append(f"segment_duration_seconds = ${i}::integer")
            values.append(segment_duration_seconds); i += 1
        if duration_seconds is not None:
            fields.append(f"duration_seconds = ${i}::numeric")
            values.append(duration_seconds); i += 1
        if thumbnail_object_key is not None:
            fields.append(f"thumbnail_object_key = ${i}::text")
            values.append(thumbnail_object_key); i += 1
        if transcode_error is not None:
            fields.append(f"transcode_error = ${i}::text")
            values.append(transcode_error); i += 1

        values.append(asset_id)
        pool = await self.conn.pg
        async with pool.acquire() as conn:
            await conn.execute(
                f"UPDATE nolbir_flutter.media_assets SET {', '.join(fields)} WHERE id = ${i}",
                *values,
            )