# python/pdf_utils.py
"""
Kupon PDF kart üretici (ReportLab).
- A4 sayfa, 2 sütun x 4 satır = 8 kart/sayfa
- Her kart: QR + tutar + serial + batch + kod (kısaltılmış)
- QR payload: "NOLBIR:VOUCHER:<hash_code>"
- Font: Helvetica (ReportLab built-in, Türkmen karakter desteği yok — kodlar ASCII)
"""
from __future__ import annotations

import io
import logging
from typing import Any

from reportlab.lib.pagesizes import A4
from reportlab.lib.units import cm
from reportlab.lib.colors import HexColor
from reportlab.pdfgen import canvas
from reportlab.graphics.barcode import qr
from reportlab.graphics.shapes import Drawing
from reportlab.graphics import renderPDF

log = logging.getLogger("nolbir.voucher.pdf")

# Kart düzeni
CARDS_PER_ROW = 2
CARDS_PER_PAGE = 8  # 2 x 4


def generate_voucher_pdf(
    batch_id: int,
    vouchers: list[dict[str, Any]],
    currency: int,
    total_amount: float,
    voucher_count: int,
) -> bytes:
    """
    Kupon PDF'ini üret ve bytes olarak döndür.

    Args:
        batch_id: Parti ID
        vouchers: [{id, hash_code, amount, currency, expiry_date}, ...]
        currency: Para birimi kodu (0=SAP, 1=USD, ...)
        total_amount: Parti toplam tutarı
        voucher_count: Kupon sayısı (raporlama için)

    Returns:
        PDF bytes
    """
    buf = io.BytesIO()
    c = canvas.Canvas(buf, pagesize=A4)
    w, h = A4

    # Para birimi kodu → sembol (kısa)
    currency_symbol = {0: "SAP", 1: "USD", 2: "EUR", 3: "TRY", 4: "TMT"}.get(currency, str(currency))

    # Kart boyutları
    margin = 1.0 * cm
    usable_w = w - 2 * margin
    usable_h = h - 2 * margin
    card_w = usable_w / CARDS_PER_ROW
    card_h = usable_h / 4  # 4 satır

    for idx, v in enumerate(vouchers):
        if idx > 0 and idx % CARDS_PER_PAGE == 0:
            c.showPage()

        page_pos = idx % CARDS_PER_PAGE
        col = page_pos % CARDS_PER_ROW
        row = page_pos // CARDS_PER_ROW

        x = margin + col * card_w
        y = margin + (3 - row) * card_h  # 4 satır: en üstten alta

        _draw_voucher_card(
            c, x, y, card_w - 6, card_h - 6,
            voucher=v,
            batch_id=batch_id,
            currency_symbol=currency_symbol,
        )

    c.save()
    pdf_bytes = buf.getvalue()
    log.info(
        "voucher_pdf üretildi: batch=%s, count=%d, size=%d bytes",
        batch_id, len(vouchers), len(pdf_bytes),
    )
    return pdf_bytes


def _draw_voucher_card(
    c: canvas.Canvas,
    x: float, y: float, w: float, h: float,
    voucher: dict[str, Any],
    batch_id: int,
    currency_symbol: str,
) -> None:
    """Tek bir kupon kartı çiz."""
    # Çerçeve
    c.setStrokeColor(HexColor("#333333"))
    c.setLineWidth(0.5)
    c.rect(x, y, w, h, fill=0)

    # Başlık şeridi
    c.setFillColor(HexColor("#1d3557"))
    c.rect(x, y + h - 18, w, 18, fill=1, stroke=0)
    c.setFillColor("white")
    c.setFont("Helvetica-Bold", 8)
    c.drawString(x + 6, y + h - 13, "NOLBIR CARD")
    c.setFont("Helvetica", 6)
    c.drawRightString(x + w - 6, y + h - 12, f"BATCH #{batch_id:04d}")

    # QR kodu
    hash_code = str(voucher.get("hash_code", ""))
    qr_payload = f"NOLBIR:VOUCHER:{hash_code}"
    qr_size = min(65.0, h - 50)  # kart yüksekliğine göre sınırla
    try:
        qr_code = qr.QrCodeWidget(qr_payload)
        bounds = qr_code.getBounds()
        qr_w = bounds[2] - bounds[0]
        qr_h = bounds[3] - bounds[1]
        if qr_w > 0 and qr_h > 0:
            d = Drawing(
                qr_size, qr_size,
                transform=[qr_size / qr_w, 0, 0, qr_size / qr_h, 0, 0],
            )
            d.add(qr_code)
            renderPDF.draw(d, c, x + 6, y + h - 25 - qr_size)
    except Exception as e:
        log.warning("QR çizilemedi (batch=%s, voucher=%s): %s", batch_id, voucher.get("id"), e)
        # QR çizilemezse placeholder
        c.setStrokeColor(HexColor("#cccccc"))
        c.rect(x + 6, y + h - 25 - qr_size, qr_size, qr_size, fill=0)
        c.setFillColor("black")
        c.setFont("Helvetica", 6)
        c.drawCentredString(x + 6 + qr_size / 2, y + h - 25 - qr_size / 2, "QR ERROR")

    # Tutar (sağ üst, QR'ın yanında)
    amount = voucher.get("amount", "0")
    c.setFillColor(HexColor("#111111"))
    c.setFont("Helvetica-Bold", 12)
    c.drawString(x + qr_size + 14, y + h - 35, f"{amount} {currency_symbol}")

    # Serial
    c.setFont("Helvetica", 6)
    c.setFillColor(HexColor("#555555"))
    c.drawString(x + qr_size + 14, y + h - 50, f"SN: {voucher.get('id', '?')}")

    # Son kullanma tarihi
    expiry = voucher.get("expiry_date")
    if expiry:
        try:
            expiry_str = expiry.strftime("%Y-%m-%d") if hasattr(expiry, "strftime") else str(expiry)[:10]
            c.drawString(x + qr_size + 14, y + h - 62, f"EXP: {expiry_str}")
        except Exception:
            pass

    # Alt kısım: kod (kısaltılmış)
    c.setFont("Helvetica", 5)
    c.setFillColor(HexColor("#888888"))
    short_code = hash_code[:24] + "..." if len(hash_code) > 24 else hash_code
    c.drawString(x + 6, y + 12, f"CODE: {short_code}")

    # Alt bilgi
    c.setFont("Helvetica", 5)
    c.drawString(x + 6, y + 5, "NOLBIR - SECURE VOUCHER")
    c.drawRightString(x + w - 6, y + 5, "DO NOT SHARE")