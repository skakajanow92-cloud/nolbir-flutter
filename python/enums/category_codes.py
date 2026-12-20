"""
==============================================================================
BUSINESS CATEGORIES (Python tarafı) — kaynak: business_category_map.json
------------------------------------------------------------------------------
nodejs/src/enums/categoryCodes.js'in BİREBİR karşılığı.

TEK global enum `business_category`; kolon adı tabloya göre eşlenir.
Kod <-> label için: to_label('business_category', 101) / decode_row('listings', row).
category_code kolonu her tabloda business_category DEĞİLDİR
(tax_rates_and_rules.category_code -> tax_category); decode_row(tablo, satır) kullan.

Kodlar: grup = sıra*100; yaprak = grup+1..98; "Diğer" yaprağı = grup+99.
Grubu: code - (code % 100). 0 / None = "tüm kategoriler" (yaprak değildir).

Gerekli ortam değişkeni: BUSINESS_CATEGORY_MAP_PATH
==============================================================================
"""

from __future__ import annotations

from typing import Any, Iterable

from .definitions import EnumError, code_key, is_js_number, load_json_registry
from .license_types import get_license
from .permit_types import get_category_permit_override

CATEGORY_MAP: dict = load_json_registry("BUSINESS_CATEGORY_MAP_PATH")

ALL_CATEGORIES = 0

GROUPS_BY_KEY: dict[str, dict] = {g["key"]: g for g in CATEGORY_MAP["groups"]}
GROUPS_BY_CODE: dict[str, dict] = {code_key(g["code"]): g for g in CATEGORY_MAP["groups"]}
CATEGORIES_BY_KEY: dict[str, dict] = {c["key"]: c for c in CATEGORY_MAP["categories"]}
CATEGORIES_BY_CODE: dict[str, dict] = {code_key(c["code"]): c for c in CATEGORY_MAP["categories"]}


def _js_mod(a: Any, b: int) -> Any:
    """JS `%` (işaret bölünenle aynı); Python'un `%` operatöründen farklıdır."""
    if isinstance(a, int):
        r = abs(a) % b
        return -r if a < 0 else r
    import math

    return math.fmod(a, b)


def get_group_code(code: Any) -> Any:
    """Bir kodun (yaprak veya grup) grup kodunu döner."""
    return code - _js_mod(code, 100)


def is_group_code(code: Any) -> bool:
    return code_key(code) in GROUPS_BY_CODE


def is_leaf_code(code: Any) -> bool:
    """Yaprak mı? (grup kodu ve 0 yaprak değildir.)"""
    return code_key(code) in CATEGORIES_BY_CODE


def get_group(key_or_code: Any) -> dict:
    if is_js_number(key_or_code):
        g = GROUPS_BY_CODE.get(code_key(key_or_code))
    else:
        g = GROUPS_BY_KEY.get(key_or_code) if isinstance(key_or_code, str) else None
    if not g:
        raise EnumError(f"[categoryCodes] Tanımsız kategori grubu: {key_or_code}")
    return g


def get_category(key_or_code: Any) -> dict:
    if is_js_number(key_or_code):
        c = CATEGORIES_BY_CODE.get(code_key(key_or_code))
    else:
        c = CATEGORIES_BY_KEY.get(key_or_code) if isinstance(key_or_code, str) else None
    if not c:
        raise EnumError(f"[categoryCodes] Tanımsız kategori yaprağı: {key_or_code}")
    return c


def get_all_groups() -> list[dict]:
    return [dict(g) for g in CATEGORY_MAP["groups"]]


def get_categories_for_group(group_key_or_code: Any) -> list[dict]:
    """Bir gruptaki yapraklar (dropdown için)."""
    g = get_group(group_key_or_code)
    return [dict(c) for c in CATEGORY_MAP["categories"] if c["group"] == g["key"]]


def get_group_of_category(key_or_code: Any) -> dict:
    """Yaprağın ait olduğu grup nesnesi."""
    return get_group(get_category(key_or_code)["group"])


def is_restricted(key_or_code: Any) -> bool:
    return get_category(key_or_code).get("restricted") is True


def get_licenses_allowed_for_category(key_or_code: Any) -> list[str]:
    """Kategoriyi satabilen lisans key'leri (grubun licenses listesi)."""
    return list(get_group_of_category(key_or_code)["licenses"])


def can_licenses_sell_category(seller_license_keys_or_codes: Iterable[Any] | None, category_key_or_code: Any) -> bool:
    """
    Satıcı kurumun lisansları arasında kategorinin grubuna izinli en az bir
    lisans var mı? (Yoksa ilan yayınlanamaz.) Ülke kuralı (category_country_rules)
    ve izin doğrulaması ayrıca DB tarafında kontrol edilir.
    """
    allowed = set(get_licenses_allowed_for_category(category_key_or_code))
    return any(get_license(l)["key"] in allowed for l in (seller_license_keys_or_codes or []))


def get_required_permit_for_category(key_or_code: Any) -> str | None:
    """Kategori için lisans izninden farklı/ek gereken izin türü key'i (yoksa None)."""
    return get_category_permit_override(get_category(key_or_code)["key"])
