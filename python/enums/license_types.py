"""
==============================================================================
LICENSE TYPES (Python tarafı) — kaynak: license_map.json
------------------------------------------------------------------------------
nodejs/src/enums/licenseTypes.js'in BİREBİR karşılığı.

license_type TEK global enum'dur (app_id yok). Kod <-> label çevirisi
index.to_label('license_type', 10) -> 'BANKING'. Bu modül license_map.json'daki
ÜST-VERİYİ sunar: grup, münhasırlık, gereken izin türleri, ilan detay
tabloları, regulated bayrağı.

Gerekli ortam değişkeni: LICENSE_MAP_PATH
==============================================================================
"""

from __future__ import annotations

from typing import Any, Iterable

from .definitions import EnumError, code_key, is_js_number, load_json_registry

LICENSE_MAP: dict = load_json_registry("LICENSE_MAP_PATH")

LICENSES_BY_KEY: dict[str, dict] = {l["key"]: l for l in LICENSE_MAP["licenses"]}
# JS nesne anahtarı semantiği: kod metin olarak saklanır.
LICENSES_BY_CODE: dict[str, dict] = {code_key(l["code"]): l for l in LICENSE_MAP["licenses"]}

# Her kurumun lisansından bağımsız sahip olması gereken izin türleri (key).
BASELINE_PERMITS: list[str] = LICENSE_MAP["baseline_permits"]

# Kurulumda sırayla verilen platform lisansları (key).
PLATFORM_BOOTSTRAP_ORDER: list[str] = LICENSE_MAP["platform_bootstrap"]["order"]

# { GROUP_KEY: 'açıklama' }
LICENSE_GROUPS: dict[str, str] = LICENSE_MAP["groups"]


def get_license(key_or_code: Any) -> dict:
    if is_js_number(key_or_code):
        lic = LICENSES_BY_CODE.get(code_key(key_or_code))
    else:
        lic = LICENSES_BY_KEY.get(key_or_code) if isinstance(key_or_code, str) else None
    if not lic:
        raise EnumError(f"[licenseTypes] Tanımsız license_type: {key_or_code}")
    return lic


def get_all_licenses() -> list[dict]:
    """Tüm lisanslar (dropdown/select için)."""
    return [dict(l) for l in LICENSE_MAP["licenses"]]


def get_licenses_by_group(group: str) -> list[dict]:
    return [dict(l) for l in LICENSE_MAP["licenses"] if l["group"] == group]


def is_exclusive(key_or_code: Any) -> bool:
    """PLATFORM lisansları (code 0-2) münhasırdır; exclusive_scope: GLOBAL | PER_COUNTRY."""
    return get_license(key_or_code).get("is_exclusive") is True


def get_exclusive_scope(key_or_code: Any) -> str | None:
    lic = get_license(key_or_code)
    return (lic.get("exclusive_scope") or None) if lic.get("is_exclusive") else None


def is_regulated(key_or_code: Any) -> bool:
    return get_license(key_or_code).get("regulated") is True


def get_required_permit_keys(license_keys_or_codes: Iterable[Any] | None) -> list[str]:
    """
    Verilen lisanslar için doğrulanması gereken izin türleri (key):
    baseline + regulated lisansların permits'i. (regulated=false lisanslarda
    yalnızca baseline gerekir.) Belge doğrulaması (VERIFIED, süresi dolmamış)
    bu fonksiyonun kapsamı dışındadır — yalnızca "hangi türler" listesini verir.
    """
    required: dict[str, None] = dict.fromkeys(BASELINE_PERMITS)  # sıralı küme
    for lic in license_keys_or_codes or []:
        l = get_license(lic)
        if l.get("regulated"):
            for p in l["permits"]:
                required.setdefault(p, None)
    return list(required)


def get_detail_tables(license_keys_or_codes: Iterable[Any] | None) -> list[str]:
    """İlan detay tabloları (Mongo/SQL referansı) — birden çok lisans için birleşim."""
    out: dict[str, None] = {}
    for lic in license_keys_or_codes or []:
        for d in get_license(lic)["detail"]:
            out.setdefault(d, None)
    return list(out)
