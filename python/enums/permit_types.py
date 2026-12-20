"""
==============================================================================
PERMIT TYPES (Python tarafı) — kaynak: permit_type_map.json
------------------------------------------------------------------------------
nodejs/src/enums/permitTypes.js'in BİREBİR karşılığı.

permit_type = kurumun resmi makamdan aldığı izin/ruhsat TÜRÜ (ülkeden
bağımsız kod). Kod <-> label için index.to_label/to_value('permit_type', ...);
bu modül üst-veriyi taşır: scope, issuer_kind, has_expiry,
required_by_licenses ve category_permit_overrides.

Gerekli ortam değişkeni: PERMIT_TYPE_MAP_PATH
==============================================================================
"""

from __future__ import annotations

from typing import Any

from .definitions import EnumError, code_key, is_js_number, load_json_registry

PERMIT_MAP: dict = load_json_registry("PERMIT_TYPE_MAP_PATH")

PERMIT_TYPES_BY_KEY: dict[str, dict] = {p["key"]: p for p in PERMIT_MAP["permit_types"]}
PERMIT_TYPES_BY_CODE: dict[str, dict] = {code_key(p["code"]): p for p in PERMIT_MAP["permit_types"]}

# Kategori yaprağı key'i -> lisans izninden farklı/ek gereken TEK izin türü key'i.
CATEGORY_PERMIT_OVERRIDES: dict[str, str] = PERMIT_MAP["category_permit_overrides"]


def get_permit_type(key_or_code: Any) -> dict:
    if is_js_number(key_or_code):
        p = PERMIT_TYPES_BY_CODE.get(code_key(key_or_code))
    else:
        p = PERMIT_TYPES_BY_KEY.get(key_or_code) if isinstance(key_or_code, str) else None
    if not p:
        raise EnumError(f"[permitTypes] Tanımsız permit_type: {key_or_code}")
    return p


def get_all_permit_types() -> list[dict]:
    return [dict(p) for p in PERMIT_MAP["permit_types"]]


def get_permit_scope(key_or_code: Any) -> str:
    """scope: 'INSTITUTION' | 'BRANCH' | 'BOTH'"""
    return get_permit_type(key_or_code)["scope"]


def get_category_permit_override(category_key: str) -> str | None:
    """Kategori için ek izin gerekiyorsa permit key'i, yoksa None."""
    return CATEGORY_PERMIT_OVERRIDES.get(category_key) or None
