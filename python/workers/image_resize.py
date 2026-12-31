"""Resim küçültme: uzun kenar en fazla MAX_SIDE piksel. Format (mime_type) korunur."""
import io
import os
from typing import Optional

from PIL import Image, ImageOps  # type: ignore

MAX_SIDE = int(os.getenv("IMAGE_MAX_SIDE", "1080"))
QUALITY = int(os.getenv("IMAGE_QUALITY", "82"))

# media_category: fotoğraf post, story, profil, ikinci el, dating galeri
RESIZE_CATEGORIES = {21, 22, 23, 25, 26}
# mime_type kodu → (Pillow formatı, content-type)
RESIZE_MIMES = {0: ("JPEG", "image/jpeg"), 1: ("PNG", "image/png"), 2: ("WEBP", "image/webp")}


def resize_image(data: bytes, mime_code: int) -> Optional[bytes]:
    """Küçültülmüş baytları döner; kazanç yoksa veya animasyonluysa None."""
    fmt = RESIZE_MIMES[mime_code][0]
    with Image.open(io.BytesIO(data)) as src:
        if getattr(src, "is_animated", False):
            return None
        icc = src.info.get("icc_profile")
        img = ImageOps.exif_transpose(src)  # telefon fotoğrafları yan dönmesin
        img.thumbnail((MAX_SIDE, MAX_SIDE), Image.Resampling.LANCZOS)
        out = io.BytesIO()
        extra = {"icc_profile": icc} if icc else {}
        if fmt == "JPEG":
            if img.mode not in ("RGB", "L"):
                img = img.convert("RGB")
            img.save(out, fmt, quality=QUALITY, optimize=True, progressive=True, **extra)
        elif fmt == "PNG":
            img.save(out, fmt, optimize=True, **extra)
        else:
            img.save(out, fmt, quality=QUALITY, method=4, **extra)
    result = out.getvalue()
    return result if len(result) < len(data) else None