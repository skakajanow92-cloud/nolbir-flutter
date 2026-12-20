# python/scripts/make_test_docs.py
#
# TÄZELEME (GELİŞTİRME) ÜÇIN SANAL RESMINAMA DOKUMENTLERI
# ------------------------------------------------------------
# Bu resminamalar HAKYKY DÄL. Diňe genesis /genesis/docs akymyny
# barlamak üçin taýýarlanýar. Her sahypada "NUSGA — DIŇE TEST ÜÇIN"
# nyşany bar. Önümçilikde hakyky resminamalar bilen çalşylmaly.
# python scripts/make_test_docs.py
# ------------------------------------------------------------

import os
from reportlab.lib.pagesizes import A4
from reportlab.lib.units import cm
from reportlab.lib.colors import HexColor, grey
from reportlab.pdfgen import canvas
from reportlab.pdfbase.pdfmetrics import stringWidth
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont

# ------------------------------------------------------------
# TÜRKMEN/TÜRK KARAKTER DESTEĞI (ş, ç, ü, ň, ž, ý)
# ------------------------------------------------------------
def register_fonts():
    candidates_regular = [
        r"C:\Windows\Fonts\arial.ttf",
        r"C:\Windows\Fonts\segoeui.ttf",
        os.path.join(os.path.dirname(__file__), "fonts", "DejaVuSans.ttf"),
        os.path.join(os.path.dirname(__file__), "fonts", "NotoSans-Regular.ttf"),
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/System/Library/Fonts/Supplemental/Arial.ttf",
    ]
    candidates_bold = [
        r"C:\Windows\Fonts\arialbd.ttf",
        r"C:\Windows\Fonts\segoeuib.ttf",
        os.path.join(os.path.dirname(__file__), "fonts", "DejaVuSans-Bold.ttf"),
        os.path.join(os.path.dirname(__file__), "fonts", "NotoSans-Bold.ttf"),
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
        "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
    ]
    candidates_mono = [
        r"C:\Windows\Fonts\consola.ttf",
        r"C:\Windows\Fonts\cour.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
    ]
    def find(paths, name):
        for p in paths:
            if p and os.path.exists(p):
                pdfmetrics.registerFont(TTFont(name, p))
                return
        raise FileNotFoundError(
            f"Şrift tapylmady: {name}. {paths[0]} ýoluny barla "
            f"ýa-da fonts/DejaVuSans.ttf goş."
        )
    find(candidates_regular, "Uni")
    find(candidates_bold,    "Uni-Bold")
    find(candidates_mono,    "Uni-Mono")

register_fonts()

OUT_DIR = os.path.join(os.path.dirname(__file__), "out")
os.makedirs(OUT_DIR, exist_ok=True)

# --- Founder maglumatlary (test) ---
FOUNDER = {
    "surname": "SOHBET",
    "given_name": "KAKAJANOW",
    "full_name": "Kakajanow Sohbet",
    "birth_date": "17.02.1993",
    "birth_place": "Aşgabat / Türkmenistan",
    "nationality": "TÜRKMENISTAN",
    "passport_no": "TR-TEST-0001993",
    "issue_date": "01.03.2024",
    "expiry_date": "01.03.2034",
    "issuing_authority": "Türkmenistanyň Döwlet migrasiýa gullugy (NUSGA)",
}

# --- Kompaniýa maglumatlary (test) ---
COMPANY = {
    "name": "Nolbir Yazylym Hususy Karhanasy",
    "name_en": "Nolbir Yazlym Private Enterprise",
    "country": "TÜRKMENISTAN",
    "city": "Aşgabat",
    "legal_form": "Hususy karhana (Private Enterprise / Limited)",
    "tax_number": "TM-TEST-55443322",
    "registration_number": "TM-TEST-REG-2024-778899",
    "address": "Büzmeýin etraby, Magtymguly şaýoly 17, Aşgabat, Türkmenistan",
    "activity": "Programma üpjünçiligi işläp düzme we maglumat tehnologiýalary",
    "activity_en": "Software development and information technology services",
    "director": "Kakajanow Sohbet",
    "currency": "TMT (Türkmen manady)",
    "founded_date": "01.03.2024",
    "authority": "Türkmenistanyň Senagat we telekommunikasiýa ministrligi (NUSGA)",
}


# ------------------------------------------------------------
# Kömekçi funksiýalar
# ------------------------------------------------------------
def watermark(c, w, h, text="NUSGA — DIŇE TEST ÜÇIN"):
    c.saveState()
    c.setFont("Uni-Bold", 80)
    c.setFillColor(HexColor("#e63946"), alpha=0.12)
    c.translate(w / 2, h / 2)
    c.rotate(30)
    c.drawCentredString(0, 0, text)
    c.restoreState()


def header(c, w, h, title, subtitle=None):
    c.setFillColor(HexColor("#1d3557"))
    c.rect(0, h - 3.2 * cm, w, 3.2 * cm, fill=1, stroke=0)
    c.setFillColor("white")
    c.setFont("Uni-Bold", 18)
    c.drawString(2 * cm, h - 1.9 * cm, title)
    if subtitle:
        c.setFont("Uni", 11)
        c.drawString(2 * cm, h - 2.6 * cm, subtitle)
    c.setFillColor(HexColor("#333333"))


def footer(c, w, page_label):
    c.setFont("Uni", 8)
    c.setFillColor(grey)
    c.drawString(
        2 * cm, 1.1 * cm,
        "TÄZELEME (GELİŞTİRME) ÜÇIN TAÝÝARLANAN SANAL RESMINAMADYR. "
        "HAKYKY RESMINAMA DÄL."
    )
    c.drawRightString(w - 2 * cm, 1.1 * cm, page_label)


def labeled(c, x, y, label, value, label_w=4.6 * cm):
    c.setFont("Uni-Bold", 10)
    c.setFillColor(HexColor("#555555"))
    c.drawString(x, y, label)
    c.setFont("Uni", 11)
    c.setFillColor(HexColor("#111111"))
    c.drawString(x + label_w, y, value)


# ------------------------------------------------------------
# 1. Founder şahsyýet resminamasy (pasport nusgasy)
# ------------------------------------------------------------
def make_passport():
    path = os.path.join(OUT_DIR, "founder_id_document.pdf")
    c = canvas.Canvas(path, pagesize=A4)
    w, h = A4
    watermark(c, w, h, "PASPORTS — NUSGA")

    header(
        c, w, h,
        "TÜRKMENISTAN",
        "Döwlet migrasiýa gullugy — NUSGA PASPORTS — HAKYKY DÄL"
    )

    y = h - 5 * cm
    c.setFont("Uni-Bold", 13)
    c.drawString(2 * cm, y, "Surat / Photograph")
    c.rect(2 * cm, y - 4.5 * cm, 3.5 * cm, 4.5 * cm, stroke=1, fill=0)
    c.setFont("Uni", 9)
    c.drawCentredString(2 * cm + 1.75 * cm, y - 2.3 * cm, "(nusga — surat ýok)")

    x = 6.5 * cm
    yl = h - 5 * cm
    labeled(c, x, yl,             "Familiýasy:", FOUNDER["surname"])
    labeled(c, x, yl - 0.9 * cm, "Ady:", FOUNDER["given_name"])
    labeled(c, x, yl - 1.8 * cm, "Doly ady:", FOUNDER["full_name"])
    labeled(c, x, yl - 2.7 * cm, "Doglan senesi:", FOUNDER["birth_date"])
    labeled(c, x, yl - 3.6 * cm, "Doglan ýeri:", FOUNDER["birth_place"])
    labeled(c, x, yl - 4.5 * cm, "Raýatlygy:", FOUNDER["nationality"])
    labeled(c, x, yl - 5.4 * cm, "Pasport belgisi:", FOUNDER["passport_no"])
    labeled(c, x, yl - 6.3 * cm, "Berlen senesi:", FOUNDER["issue_date"])
    labeled(c, x, yl - 7.2 * cm, "Möhleti gutarýar:", FOUNDER["expiry_date"])
    labeled(c, x, yl - 8.1 * cm, "Berlen edara:", FOUNDER["issuing_authority"])

    mrz_y = 5 * cm
    c.setFillColor(HexColor("#f1f1f1"))
    c.rect(1.5 * cm, mrz_y - 1.5 * cm, w - 3 * cm, 2 * cm, fill=1, stroke=0)
    c.setFillColor("black")
    c.setFont("Uni-Mono", 9)
    c.drawString(2 * cm, mrz_y, "P<TMNUSGA<<TEST<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<")
    c.drawString(2 * cm, mrz_y - 0.45 * cm, "TRTEST0001993TM<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<0")
    c.drawString(2 * cm, mrz_y - 0.9 * cm, "SOHBET<<KAKAJANOW<<<<<<<<<<<<<<<<<<<<<<<<<<<<")

    footer(c, w, "Sahypa 1 / 1")
    c.showPage()
    c.save()
    print("✓", path)


# ------------------------------------------------------------
# 2. Salgyt haty (Vergi levhası)
# ------------------------------------------------------------
def make_tax_certificate():
    path = os.path.join(OUT_DIR, "company_tax_cert.pdf")
    c = canvas.Canvas(path, pagesize=A4)
    w, h = A4
    watermark(c, w, h, "SALGYT HATY — NUSGA")
    header(
        c, w, h,
        "TÜRKMENISTAN — SALGYT HASAPLANYŞMA HATY (NUSGA)",
        "Türkmenistanyň Baş Döwlet salgyt gullugy — NUSGA"
    )

    y = h - 5 * cm
    c.setFont("Uni-Bold", 14)
    c.drawString(2 * cm, y, "SALGYT HASAPLANYŞMA HATY / TAX REGISTRATION CERTIFICATE")
    y -= 1.2 * cm
    c.setFont("Uni", 11)
    c.drawString(2 * cm, y, "Bu resminama diňe täzeleme (geliştirme) barlagy üçindir. "
                          "Hakyky salgyt hasaba alyş resminamasy däldir.")

    y -= 1.5 * cm
    labeled(c, 2 * cm, y,             "Salgyt belgisi / Tax No:", COMPANY["tax_number"])
    labeled(c, 2 * cm, y - 0.9 * cm,  "Kompaniýanyň ady / Company:", COMPANY["name"])
    labeled(c, 2 * cm, y - 1.8 * cm,  "Iňlisçe ady / English name:", COMPANY["name_en"])
    labeled(c, 2 * cm, y - 2.7 * cm,  "Ýurt / Country:", COMPANY["country"])
    labeled(c, 2 * cm, y - 3.6 * cm,  "Şäher / City:", COMPANY["city"])
    labeled(c, 2 * cm, y - 4.5 * cm,  "Hukuk formasy:", COMPANY["legal_form"])
    labeled(c, 2 * cm, y - 5.4 * cm,  "Salgysy / Address:", COMPANY["address"])
    labeled(c, 2 * cm, y - 6.3 * cm,  "Iş ugry / Activity:", COMPANY["activity"])
    labeled(c, 2 * cm, y - 7.2 * cm,  "Iňlisçe iş ugry:", COMPANY["activity_en"])
    labeled(c, 2 * cm, y - 8.1 * cm,  "Döredilen senesi:", COMPANY["founded_date"])
    labeled(c, 2 * cm, y - 9.0 * cm,  "Direktory / Director:", COMPANY["director"])
    labeled(c, 2 * cm, y - 9.9 * cm,  "Pul birligi:", COMPANY["currency"])

    c.setStrokeColor(HexColor("#1d3557"))
    c.setLineWidth(1.5)
    c.rect(w - 8 * cm, 4.5 * cm, 6 * cm, 3 * cm)
    c.setFont("Uni-Bold", 9)
    c.setFillColor(HexColor("#1d3557"))
    c.drawCentredString(w - 5 * cm, 6.7 * cm, "NUSGA SALGYT EDARASY")
    c.setFont("Uni", 8)
    c.drawCentredString(w - 5 * cm, 6.2 * cm, "Bu resminama hakyky däldir")
    c.drawCentredString(w - 5 * cm, 5.7 * cm, "Diňe programma üpjünçiligi barlagy üçin")
    c.drawCentredString(w - 5 * cm, 5.1 * cm, f"Resminama belgisi: {COMPANY['tax_number']}")

    footer(c, w, "Sahypa 1 / 1")
    c.showPage()
    c.save()
    print("✓", path)


# ------------------------------------------------------------
# 3. Iş alyp barmak rugsady (Faaliyet izni)
# ------------------------------------------------------------
def make_activity_permit():
    path = os.path.join(OUT_DIR, "company_activity_permit.pdf")
    c = canvas.Canvas(path, pagesize=A4)
    w, h = A4
    watermark(c, w, h, "IŞ RUGSADY — NUSGA")
    header(
        c, w, h,
        "TÜRKMENISTAN — IŞGÄR YOL BERIŞ HATY (NUSGA)",
        "Iş alyp barmak rugsady — NUSGA"
    )

    y = h - 5 * cm
    c.setFont("Uni-Bold", 14)
    c.drawString(2 * cm, y, "IŞGÄR YOL BERIŞ HATY / BUSINESS OPERATION PERMIT")
    y -= 1.0 * cm
    c.setFont("Uni", 11)
    c.drawString(2 * cm, y, "Bu resminama diňe täzeleme barlagy üçindir. "
                          "Hakyky rugsat resminamasy däldir.")

    y -= 1.6 * cm
    labeled(c, 2 * cm, y,             "Rugsat belgisi / Permit No:",
            f"RUGSAT-TEST-{COMPANY['registration_number']}")
    labeled(c, 2 * cm, y - 0.9 * cm,  "Edara / Company:", COMPANY["name"])
    labeled(c, 2 * cm, y - 1.8 * cm,  "Salgyt belgisi:", COMPANY["tax_number"])
    labeled(c, 2 * cm, y - 2.7 * cm,  "Hasaba alyş belgisi:", COMPANY["registration_number"])
    labeled(c, 2 * cm, y - 3.6 * cm,  "Salgysy:", COMPANY["address"])
    labeled(c, 2 * cm, y - 4.5 * cm,  "Iş ugry:", COMPANY["activity"])
    labeled(c, 2 * cm, y - 5.4 * cm,  "Iş ugry (EN):", COMPANY["activity_en"])
    labeled(c, 2 * cm, y - 6.3 * cm,  "Güýje girýän senesi:", "01.03.2024")
    labeled(c, 2 * cm, y - 7.2 * cm,  "Möhleti gutarýan senesi:", "01.03.2029")
    labeled(c, 2 * cm, y - 8.1 * cm,  "Berlen edara:", COMPANY["authority"])

    c.setStrokeColor(HexColor("#1d3557"))
    c.setLineWidth(1.5)
    c.rect(w - 9 * cm, 4.5 * cm, 7 * cm, 3 * cm)
    c.setFont("Uni-Bold", 9)
    c.setFillColor(HexColor("#1d3557"))
    c.drawCentredString(w - 5.5 * cm, 6.7 * cm, "TÜRKMENISTANYŇ YGTYÝARLY EDARASY (NUSGA)")
    c.setFont("Uni", 8)
    c.drawCentredString(w - 5.5 * cm, 6.1 * cm, "Bu resminama hakyky däldir")
    c.drawCentredString(w - 5.5 * cm, 5.6 * cm, "Diňe programma üpjünçiligi barlagy üçin")
    c.drawCentredString(w - 5.5 * cm, 5.0 * cm, "Senesi: 01.03.2024")

    footer(c, w, "Sahypa 1 / 1")
    c.showPage()
    c.save()
    print("✓", path)


# ------------------------------------------------------------
# 4. Dörediş şertnamasy (Kuruluş sözleşmesi)
# ------------------------------------------------------------
def make_incorporation_contract():
    path = os.path.join(OUT_DIR, "incorporation_contract.pdf")
    c = canvas.Canvas(path, pagesize=A4)
    w, h = A4
    watermark(c, w, h, "DÖREDIŞ ŞERTNAMASY — NUSGA")
    header(
        c, w, h,
        "TÜRKMENISTAN — HUSUSY KARHANA DÖREDIŞ ŞERTNAMASY",
        "Dörediş şertnamasy — NUSGA"
    )

    y = h - 5 * cm
    c.setFont("Uni-Bold", 14)
    c.drawString(2 * cm, y, "HUSUSY KARHANANY DÖREDIŞ ŞERTNAMASY")
    y -= 0.7 * cm
    c.setFont("Uni", 11)
    c.drawString(2 * cm, y, "Incorporation Contract — NUSGA")

    y -= 1.2 * cm
    text = [
        "Bu şertnama, aşakda maglumatlary görkezilen esaslandyryjy tarapyndan,",
        "Türkmenistanyň kanunçylygyna laýyklykda Hususy karhana döretmek",
        "maksady bilen düzüldi. Resminama diňe täzeleme barlagy üçindir;",
        "hakyky söwda hasaba alyş ýazgysy hasaplanmaýar.",
        "",
        "MADDE 1 — Esaslandyryjy / Founder:",
        f"  Doly ady: {FOUNDER['full_name']}",
        f"  Doglan senesi: {FOUNDER['birth_date']}",
        f"  Pasport belgisi: {FOUNDER['passport_no']}",
        f"  Raýatlygy: {FOUNDER['nationality']}",
        "",
        "MADDE 2 — Kompaniýa / Company:",
        f"  Söwda ady: {COMPANY['name']}",
        f"  Iňlisçe ady: {COMPANY['name_en']}",
        f"  Hukuk formasy: {COMPANY['legal_form']}",
        f"  Ýurdy: {COMPANY['country']}",
        f"  Şäheri: {COMPANY['city']}",
        f"  Salgysy: {COMPANY['address']}",
        f"  Hasaba alyş belgisi: {COMPANY['registration_number']}",
        f"  Salgyt belgisi: {COMPANY['tax_number']}",
        "",
        "MADDE 3 — Maýa / Capital:",
        "  Kompaniýanyň başlangyç maýasy 100.000 TMT.",
        "  Bu maýa ýeke-täk esaslandyryjy tarapyndan kepillendirilýär.",
        "",
        "MADDE 4 — Iş ugry / Activity:",
        f"  {COMPANY['activity']}",
        f"  ({COMPANY['activity_en']})",
        "",
        "MADDE 5 — Dolandyryş / Management:",
        f"  Direktor wezipesine {COMPANY['director']} bellenildi.",
        "",
        "MADDE 6 — Güýje girmek / Effectiveness:",
        f"  Şertnama {COMPANY['founded_date']} senesinde güýje girýär.",
        "",
        "Gol çekişler / Signatures:",
        "",
        "  Esaslandyryjy: ____________________________",
        f"  {FOUNDER['full_name']}",
        "",
        "  Şaýat (NUSGA): ____________________________",
        "  (Bu resminama hakyky däldir)",
    ]
    for line in text:
        c.setFont("Uni-Bold" if line.startswith("MADDE") else "Uni", 11)
        c.drawString(2 * cm, y, line)
        y -= 0.55 * cm

    footer(c, w, "Sahypa 1 / 1")
    c.showPage()
    c.save()
    print("✓", path)


# ------------------------------------------------------------
# 5. Söwda hasaba alyş gazeti (Trade registry gazette)
# ------------------------------------------------------------
def make_trade_registry_gazette():
    path = os.path.join(OUT_DIR, "trade_registry_gazette.pdf")
    c = canvas.Canvas(path, pagesize=A4)
    w, h = A4
    watermark(c, w, h, "GAZET — NUSGA")
    header(
        c, w, h,
        "TÜRKMENISTAN — DÖWLET HABARLARY (NUSGA)",
        "Söwda hasaba alyş gazeti — NUSGA"
    )

    y = h - 5 * cm
    c.setFont("Uni-Bold", 16)
    c.drawString(2 * cm, y, "SÖWDA HASABA ALYŞ BILDIRIŞI")
    y -= 0.6 * cm
    c.setFont("Uni", 10)
    c.drawString(2 * cm, y,
                 "Trade Registry Announcement — NUSGA — Hakyky gazet däldir")

    y -= 1.5 * cm
    c.setFont("Uni-Bold", 12)
    c.drawString(2 * cm, y, "Täze hasaba alyş / New Registration")
    y -= 0.8 * cm

    lines = [
        f"Kompaniýanyň ady: {COMPANY['name']}",
        f"Company name (EN): {COMPANY['name_en']}",
        f"Hasaba alyş belgisi / Registration No: {COMPANY['registration_number']}",
        f"Salgyt belgisi / Tax No: {COMPANY['tax_number']}",
        f"Hukuk formasy / Legal form: {COMPANY['legal_form']}",
        f"Baş edara / Headquarters: {COMPANY['address']}",
        f"Döredilen senesi / Founded: {COMPANY['founded_date']}",
        f"Direktory / Director: {COMPANY['director']}",
        f"Iş ugry / Activity: {COMPANY['activity']}",
        f"Iş ugry (EN): {COMPANY['activity_en']}",
        f"Maýa / Capital: 100.000 TMT",
        "",
        "Ortaklar / Shareholders:",
        f"  - {FOUNDER['full_name']}  —  %100 (100.000 TMT)",
        f"    Pasport: {FOUNDER['passport_no']}",
        f"    Raýatlygy: {FOUNDER['nationality']}",
        "",
        "Ýokardaky maglumatlar TÜRKMENISTAN Söwda Hasaba Alyş gullugyna",
        "hasaba alyndy. Bu bildiriş täzeleme barlagy üçin taýýarlanan",
        "SANAL bildirişdir. Hakyky gazet bildirişi däldir;",
        "hukuk güýji ýokdur.",
    ]
    for line in lines:
        c.setFont("Uni-Bold" if line.endswith(":") else "Uni", 11)
        c.drawString(2 * cm, y, line)
        y -= 0.6 * cm

    c.setFont("Uni-Bold", 10)
    c.setFillColor(HexColor("#e63946"))
    c.drawString(2 * cm, y - 0.5 * cm,
                 "⚠ NUSGA — DIŇE TEST ÜÇIN — HAKYKY DÄL")

    footer(c, w, "Sahypa 1 / 1")
    c.showPage()
    c.save()
    print("✓", path)


# ------------------------------------------------------------
# 6. Salgy haty (Adres belgesi)
# ------------------------------------------------------------
def make_address_proof():
    path = os.path.join(OUT_DIR, "company_address_proof.pdf")
    c = canvas.Canvas(path, pagesize=A4)
    w, h = A4
    watermark(c, w, h, "SALGY HATY — NUSGA")
    header(
        c, w, h,
        "TÜRKMENISTAN — SALGY HATY (NUSGA)",
        "Salgy haty — NUSGA"
    )

    y = h - 5 * cm
    c.setFont("Uni-Bold", 14)
    c.drawString(2 * cm, y, "SALGY HATY / ADDRESS PROOF CERTIFICATE")
    y -= 0.8 * cm
    c.setFont("Uni", 11)
    c.drawString(2 * cm, y, "Bu resminama diňe täzeleme barlagy üçindir. "
                          "Hakyky salgy hasaba alyş resminamasy däldir.")

    y -= 1.5 * cm
    labeled(c, 2 * cm, y,             "Resminama belgisi:",
            f"SALGY-TEST-{COMPANY['registration_number']}")
    labeled(c, 2 * cm, y - 0.9 * cm,  "Edara:", COMPANY["name"])
    labeled(c, 2 * cm, y - 1.8 * cm,  "Salgysy:", COMPANY["address"])
    labeled(c, 2 * cm, y - 2.7 * cm,  "Şäheri:", COMPANY["city"])
    labeled(c, 2 * cm, y - 3.6 * cm,  "Ýurdy:", COMPANY["country"])
    labeled(c, 2 * cm, y - 4.5 * cm,  "Salgyt belgisi:", COMPANY["tax_number"])
    labeled(c, 2 * cm, y - 5.4 * cm,  "Hasaba alyş belgisi:", COMPANY["registration_number"])
    labeled(c, 2 * cm, y - 6.3 * cm,  "Berlen edara:",
            "Aşgabat Şäher Häkimligi (NUSGA)")
    labeled(c, 2 * cm, y - 7.2 * cm,  "Düzülen senesi:", "01.03.2024")

    c.setStrokeColor(HexColor("#1d3557"))
    c.setLineWidth(1.5)
    c.rect(w - 9 * cm, 4.5 * cm, 7 * cm, 3 * cm)
    c.setFont("Uni-Bold", 9)
    c.setFillColor(HexColor("#1d3557"))
    c.drawCentredString(w - 5.5 * cm, 6.7 * cm, "AŞGABAT ŞÄHER HÄKIMLIGI (NUSGA)")
    c.setFont("Uni", 8)
    c.drawCentredString(w - 5.5 * cm, 6.1 * cm, "Bu resminama hakyky däldir")
    c.drawCentredString(w - 5.5 * cm, 5.6 * cm, "Diňe programma üpjünçiligi barlagy üçin")
    c.drawCentredString(w - 5.5 * cm, 5.0 * cm, "Senesi: 01.03.2024")

    footer(c, w, "Sahypa 1 / 1")
    c.showPage()
    c.save()
    print("✓", path)

# ------------------------------------------------------------
# 7. Banka dekontu (Hesap açılış / bakiye)
# ------------------------------------------------------------
def make_bank_statement():
    path = os.path.join(OUT_DIR, "bank_statement.pdf")
    c = canvas.Canvas(path, pagesize=A4)
    w, h = A4
    watermark(c, w, h, "BANK DEKONTY — NUSGA")
    header(c, w, h,
           "TÜRKMENBAŞY DÖWLET TÄJIRÇILIK BANKY (NUSGA)",
           "Hesap açılış we bakiýe haty — NUSGA")

    y = h - 5 * cm
    c.setFont("Uni-Bold", 14)
    c.drawString(2 * cm, y, "HASAP AÇILIŞ HATY / ACCOUNT STATEMENT")
    y -= 0.7 * cm
    c.setFont("Uni", 11)
    c.drawString(2 * cm, y, "Bu resminama diňe täzeleme barlagy üçindir. Hakyky banka dekonty däldir.")

    y -= 1.5 * cm
    rows = [
        ("Hasap eýesi / Account holder:", COMPANY["name"]),
        ("Hasap belgisi / Account no:", "TM00TEST123456789012345678"),
        ("Bank / Bank:", "Türkmenbaşy Döwlet Täjirçilik Banky (NUSGA)"),
        ("Bank lisenziýa / License:", "TM-BANK-TEST-0001"),
        ("Hasap görnüşi / Type:", "BANK_CURRENT"),
        ("Pul birligi / Currency:", "TMT"),
        ("Açylan senesi / Opened:", "01.03.2024"),
        ("Bakiýe / Balance:", "100,000.00 TMT"),
        ("Ýagdaýy / Status:", "IŞJEŇ (ACTIVE)"),
    ]
    for label, value in rows:
        labeled(c, 2 * cm, y, label, value)
        y -= 0.9 * cm

    c.setStrokeColor(HexColor("#1d3557"))
    c.setLineWidth(1.5)
    c.rect(w - 9 * cm, 4.5 * cm, 7 * cm, 3 * cm)
    c.setFont("Uni-Bold", 9)
    c.setFillColor(HexColor("#1d3557"))
    c.drawCentredString(w - 5.5 * cm, 6.7 * cm, "TÜRKMENBAŞY BANK (NUSGA)")
    c.setFont("Uni", 8)
    c.drawCentredString(w - 5.5 * cm, 6.1 * cm, "Bu resminama hakyky däldir")
    c.drawCentredString(w - 5.5 * cm, 5.5 * cm, "Diňe programma barlagy üçin")
    c.drawCentredString(w - 5.5 * cm, 5.0 * cm, "Senesi: 01.03.2024")

    footer(c, w, "Sahypa 1 / 1")
    c.showPage()
    c.save()
    print("✓", path)

# ------------------------------------------------------------
# 8. Sermaye taahhüt belgesi
# ------------------------------------------------------------
def make_capital_proof():
    path = os.path.join(OUT_DIR, "capital_proof.pdf")
    c = canvas.Canvas(path, pagesize=A4)
    w, h = A4
    watermark(c, w, h, "MAÝA TAAHHUTNAMASY — NUSGA")
    header(c, w, h,
           "TÜRKMENISTAN — MAÝA TAAHHUTNAMASY (NUSGA)",
           "Sermaye taahhüt belgesi — NUSGA")

    y = h - 5 * cm
    c.setFont("Uni-Bold", 14)
    c.drawString(2 * cm, y, "MAÝA TAAHHUTNAMASY / CAPITAL COMMITMENT")
    y -= 0.7 * cm
    c.setFont("Uni", 11)
    c.drawString(2 * cm, y, "Bu resminama diňe täzeleme barlagy üçindir. Hakyky resminama däldir.")

    y -= 1.5 * cm
    rows = [
        ("Kompaniýa / Company:", COMPANY["name"]),
        ("Hasaba alyş belgisi:", COMPANY["registration_number"]),
        ("Salgyt belgisi:", COMPANY["tax_number"]),
        ("Esaslandyryjy / Founder:", FOUNDER["full_name"]),
        ("Pasport belgisi:", FOUNDER["passport_no"]),
        ("Maýa mukdary / Capital:", "100,000.00 TMT"),
        ("Töleg görnüşi / Payment type:", "Nagt pul (cash)"),
        ("Bildirilen senesi / Declared:", "01.03.2024"),
        ("Bellän ýeri / Place:", "Aşgabat, Türkmenistan"),
    ]
    for label, value in rows:
        labeled(c, 2 * cm, y, label, value)
        y -= 0.9 * cm

    y -= 0.6 * cm
    c.setFont("Uni", 11)
    for line in [
        "Ýokardaky esaslandyryjy, Nolbir Yazylym Hususy Karhanasynyň döredilmegi",
        "bilen baglylykda, 100,000.00 TMT möçberinde maýany doly tölemegi",
        "öz üstüne alýar. Bu resminama hakyky hukuk güýjüne eýe däldir.",
    ]:
        c.drawString(2 * cm, y, line)
        y -= 0.55 * cm

    y -= 1.0 * cm
    c.setFont("Uni-Bold", 11)
    c.drawString(2 * cm, y, "Esaslandyryjy / Founder:")
    y -= 0.6 * cm
    c.setFont("Uni", 11)
    c.drawString(2 * cm, y, f"{FOUNDER['full_name']} ____________________________")

    footer(c, w, "Sahypa 1 / 1")
    c.showPage()
    c.save()
    print("✓", path)

# ------------------------------------------------------------
# 9. Tapu (fixed asset — ofis)
# ------------------------------------------------------------
def make_asset_deed():
    path = os.path.join(OUT_DIR, "asset_deed.pdf")
    c = canvas.Canvas(path, pagesize=A4)
    w, h = A4
    watermark(c, w, h, "TAPU — NUSGA")
    header(c, w, h,
           "TÜRKMENISTAN — TAPU RESMINAMASY (NUSGA)",
           "Tapu resminamasy — NUSGA")

    y = h - 5 * cm
    c.setFont("Uni-Bold", 14)
    c.drawString(2 * cm, y, "TAPU RESMINAMASY / TITLE DEED")
    y -= 0.7 * cm
    c.setFont("Uni", 11)
    c.drawString(2 * cm, y, "Bu resminama diňe täzeleme barlagy üçindir. Hakyky tapu däldir.")

    y -= 1.5 * cm
    rows = [
        ("Eýesi / Owner:", COMPANY["name"]),
        ("Hasaba alyş belgisi:", COMPANY["registration_number"]),
        ("Gozgalmaýan emläk görnüşi:", "Ofis jaýy (Commercial office)"),
        ("Salgysy / Address:", "Büzmeýin etraby, Magtymguly şaýoly 17, Aşgabat"),
        ("Meýdany / Area:", "120 m²"),
        ("Kadastr belgisi / Cadastral no:", "TM-AŞG-2024-TEST-0001"),
        ("Bahasy / Valuation:", "60,000.00 TMT"),
        ("Döredilen senesi / Registered:", "01.03.2024"),
        ("Resminama belgisi / Doc no:", "TAPU-TEST-2024-55443322"),
    ]
    for label, value in rows:
        labeled(c, 2 * cm, y, label, value)
        y -= 0.9 * cm

    c.setStrokeColor(HexColor("#1d3557"))
    c.setLineWidth(1.5)
    c.rect(w - 9 * cm, 4.5 * cm, 7 * cm, 3 * cm)
    c.setFont("Uni-Bold", 9)
    c.setFillColor(HexColor("#1d3557"))
    c.drawCentredString(w - 5.5 * cm, 6.7 * cm, "AŞGABAT TAPU EDARASY (NUSGA)")
    c.setFont("Uni", 8)
    c.drawCentredString(w - 5.5 * cm, 6.1 * cm, "Bu resminama hakyky däldir")
    c.drawCentredString(w - 5.5 * cm, 5.5 * cm, "Diňe programma barlagy üçin")
    c.drawCentredString(w - 5.5 * cm, 5.0 * cm, "TAPU-TEST-2024-55443322")

    footer(c, w, "Sahypa 1 / 1")
    c.showPage()
    c.save()
    print("✓", path)


# ------------------------------------------------------------
# 10. Ekspertiz raporu
# ------------------------------------------------------------
def make_asset_valuation():
    path = os.path.join(OUT_DIR, "asset_valuation.pdf")
    c = canvas.Canvas(path, pagesize=A4)
    w, h = A4
    watermark(c, w, h, "BAHALANDYRYŞ — NUSGA")
    header(c, w, h,
           "TÜRKMENISTAN — BAHALANDYRYŞ HASABATY (NUSGA)",
           "Ekspertiz raporu — NUSGA")

    y = h - 5 * cm
    c.setFont("Uni-Bold", 14)
    c.drawString(2 * cm, y, "BAHALANDYRYŞ HASABATY / VALUATION REPORT")
    y -= 0.7 * cm
    c.setFont("Uni", 11)
    c.drawString(2 * cm, y, "Bu resminama diňe täzeleme barlagy üçindir. Hakyky ekspertiz däldir.")

    y -= 1.5 * cm
    rows = [
        ("Eýesi / Owner:", COMPANY["name"]),
        ("Gozgalmaýan emläk:", "Büzmeýin etraby, Magtymguly şaýoly 17, Aşgabat"),
        ("Meýdany / Area:", "120 m²"),
        ("Baha berlen senesi / Date:", "01.03.2024"),
        ("Baha kesgitleme usuly:", "Bazar bahasy (Market value)"),
        ("Baha beriji / Appraiser:", "TEST Ekspertiz Gullugy"),
        ("Netije bahasy / Valuation:", "60,000.00 TMT"),
        ("Hasabat belgisi / Report no:", "VAL-TEST-2024-998877"),
    ]
    for label, value in rows:
        labeled(c, 2 * cm, y, label, value)
        y -= 0.9 * cm

    y -= 0.5 * cm
    c.setFont("Uni", 11)
    for line in [
        "Ýokardaky emläk barlagdan geçirildi we bazar bahasy boýunça",
        "60,000.00 TMT (altmyş müň türkmen manady) diýlip kesgitlendi.",
        "Bu hasabat hakyky hukuk güýjüne eýe däldir.",
    ]:
        c.drawString(2 * cm, y, line)
        y -= 0.55 * cm

    c.setStrokeColor(HexColor("#1d3557"))
    c.setLineWidth(1.5)
    c.rect(w - 9 * cm, 4.5 * cm, 7 * cm, 3 * cm)
    c.setFont("Uni-Bold", 9)
    c.setFillColor(HexColor("#1d3557"))
    c.drawCentredString(w - 5.5 * cm, 6.7 * cm, "TEST EKSPERTIZ GULLUGY (NUSGA)")
    c.setFont("Uni", 8)
    c.drawCentredString(w - 5.5 * cm, 6.1 * cm, "Bu hasabat hakyky däldir")
    c.drawCentredString(w - 5.5 * cm, 5.5 * cm, "Diňe programma barlagy üçin")
    c.drawCentredString(w - 5.5 * cm, 5.0 * cm, "VAL-TEST-2024-998877")

    footer(c, w, "Sahypa 1 / 1")
    c.showPage()
    c.save()
    print("✓", path)

def make_bank_authorization():
    path = os.path.join(OUT_DIR, "bank_authorization.pdf")
    c = canvas.Canvas(path, pagesize=A4)
    w, h = A4
    watermark(c, w, h, "BANKA YGTYÝARY — NUSGA")
    header(c, w, h,
           "TÜRKMENBAŞY DÖWLET TÄJIRÇILIK BANKY (NUSGA)",
           "Banka adyna işlem yapma yetkisi — NUSGA")

    y = h - 5 * cm
    c.setFont("Uni-Bold", 14)
    c.drawString(2 * cm, y, "BANKA ADYNA IŞLEM ETMEK BARADA YGTYÝARLYK HATY")
    y -= 0.7 * cm
    c.setFont("Uni", 11)
    c.drawString(2 * cm, y, "Bu resminama diňe täzeleme barlagy üçindir. Hakyky resminama däldir.")

    y -= 1.5 * cm
    rows = [
        ("Bank / Bank:", "Türkmenbaşy Döwlet Täjirçilik Banky (NUSGA)"),
        ("Bank lisenziýa:", "TM-BANK-TEST-0001"),
        ("Ygtýarly edara:", "Sohbet Finans Group Hususy Karhanasy"),
        ("Faaliýet görnüşi:", "PAYMENT_SERVICES + CASH_AGENT"),
        ("Depozit hasaplary:", "TMT, USD"),
        ("Ygtýarlylyk çägi:", "Platformada voucher çykarmak we paýlamak"),
        ("Senesi / Date:", "01.03.2024"),
        ("Möhleti / Validity:", "01.03.2029"),
    ]
    for label, value in rows:
        labeled(c, 2 * cm, y, label, value)
        y -= 0.9 * cm

    y -= 1.0 * cm
    c.setFont("Uni", 11)
    for line in [
        "Türkmenbaşy Döwlet Täjirçilik Banky, Nolbir platformasynyň çäginde",
        "Sohbet Finans Group Hususy Karhanasyna öz adyndan voucher çykarmaga",
        "we paýlamaga ygtýarlylyk berýär. Bu resminama hakyky hukuk güýjüne eýe däldir.",
    ]:
        c.drawString(2 * cm, y, line)
        y -= 0.55 * cm

    footer(c, w, "Sahypa 1 / 1")
    c.showPage()
    c.save()
    print("✓", path)

# ------------------------------------------------------------
# Hemmesi
# ------------------------------------------------------------
if __name__ == "__main__":
    print(f"→ Çykyş papkasy: {OUT_DIR}")
    make_passport()
    make_tax_certificate()
    make_activity_permit()
    make_incorporation_contract()
    make_trade_registry_gazette()
    make_address_proof()
    make_bank_statement()
    make_capital_proof()
    make_asset_deed()
    make_asset_valuation()
    make_bank_authorization()
    print("✓ 10 resminama taýýarlandy.")