"""
==============================================================================
ENUM DEFINITIONS - Nolbir Platform (Python tarafı)
------------------------------------------------------------------------------
nodejs/src/enums/definitions.js'in BİREBİR karşılığı.

Veri, Node.js VE Python FastAPI'nin ORTAK okuduğu registry dosyalarından
yüklenir. Tek doğruluk kaynağı enum_maps.json'dur:

  {
    "version": 1,
    "enums":   { "<enum_adı>": { "<kod>": "<LABEL>", ... }, ... },
    "columns": { "<tablo>.<kolon>": "<enum_adı>", ... }
  }

Gerekli ortam değişkenleri (shared/.env):
  ENUM_MAPS_PATH             -> $REGISTRY_ROOT/enums/enum_maps.json
  LICENSE_MAP_PATH           -> $REGISTRY_ROOT/.../license_map.json
  BUSINESS_CATEGORY_MAP_PATH -> $REGISTRY_ROOT/.../business_category_map.json
  PERMIT_TYPE_MAP_PATH       -> $REGISTRY_ROOT/.../permit_type_map.json

ÖNEMLİ: Bu modül import edilirken ortam değişkenleri okunur; server.py'de
load_dotenv(...) çağrısından SONRA import edilmelidir.
==============================================================================
"""

from __future__ import annotations

import json
import os
from typing import Any

#SUPPORTED_VERSIONS = frozenset({1, 2})

class EnumError(Exception):
    """JS tarafındaki `throw new Error(...)` karşılığı."""


def code_key(value: Any) -> str:
    """
    JS'te nesne anahtarı olarak kullanılan sayının metin karşılığı.
    ENUM_LABELS[enumName][1] ile ENUM_LABELS[enumName]["1"] aynı yere düşer;
    1.0 da "1" olur.
    """
    if isinstance(value, float) and value.is_integer():
        return str(int(value))
    return str(value)


def is_js_number(value: Any) -> bool:
    """JS `typeof x === 'number'` karşılığı (bool sayı değildir)."""
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def js_key_order(keys: list[str]) -> list[str]:
    """
    JS nesnelerinde anahtar sırası: önce tamsayı-benzeri anahtarlar artan
    sırada, sonra diğerleri ekleme sırasında. Python dict'i yalnızca ekleme
    sırasını korur; çıktı sırasının (örn. enumSchema) Node ile aynı olması
    için bu sıralama taklit edilir.
    """
    index_keys = [
        k for k in keys
        if k.isascii() and k.isdigit() and str(int(k)) == k and int(k) < 2**32 - 1
    ]
    index_set = set(index_keys)
    index_keys.sort(key=int)
    return index_keys + [k for k in keys if k not in index_set]


def _js_integer(code: str) -> int | None:
    """`Number(code)` + `Number.isInteger` karşılığı. Tamsayı değilse None."""
    s = code.strip()
    if s == "":
        return 0  # Number("") === 0
    if "_" in s:
        return None  # Python float() '1_0' kabul eder, JS NaN verir
    try:
        f = float(s)
    except ValueError:
        return None
    if f != f or f in (float("inf"), float("-inf")) or not f.is_integer():
        return None
    return int(f)

SUPPORTED_VERSION = 2

def load_json_registry(env_var_name: str) -> Any:
    configured_path = os.environ.get(env_var_name)
    if not configured_path:
        raise EnumError(
            f'[enums] "{env_var_name}" ortam değişkeni tanımlı değil. _env dosyasını kontrol et '
            f"(REGISTRY_ROOT ve {env_var_name} satırları eklenmiş olmalı)."
        )

    resolved_path = os.path.abspath(configured_path)
    try:
        with open(resolved_path, "r", encoding="utf-8") as fh:
            raw = fh.read()
    except OSError as err:
        raise EnumError(
            f'[enums] Registry dosyası okunamadı: "{resolved_path}" (env: {env_var_name}). '
            f"REGISTRY_ROOT doğru mu ve dosya orada mı kontrol et. Orijinal hata: {err}"
        ) from err

    try:
        parsed = json.loads(raw)
    except ValueError as err:
        raise EnumError(f'[enums] "{resolved_path}" geçerli bir JSON değil: {err}') from err

    if isinstance(parsed, dict) and "version" in parsed and parsed["version"] != SUPPORTED_VERSION:
        raise EnumError(
            f'[enums] "{resolved_path}" version={parsed["version"]}; '
            f"bu kod yalnızca version={SUPPORTED_VERSION} destekliyor."
        )

    # Format 2: parçalı
    if isinstance(parsed, dict) and "parts" in parsed:
        return _load_parts(parsed, os.path.dirname(resolved_path), env_var_name)

    # Format 1: tek dosya
    return parsed


def _load_parts(main: dict, directory: str, env_var_name: str) -> dict:
    merged = {k: v for k, v in main.items() if k != "parts"}
    parts = main["parts"]

    if isinstance(parts, list):
        for part in parts:
            part_path = os.path.join(directory, part)
            try:
                with open(part_path, "r", encoding="utf-8") as fh:
                    part_data = json.load(fh)
            except (OSError, ValueError) as err:
                raise EnumError(
                    f'[enums] "{env_var_name}" — parça okunamadı: "{part_path}". Hata: {err}'
                ) from err
            _merge_part(merged, part_data, part, env_var_name)

    elif isinstance(parts, dict):
        for key, part_list in parts.items():
            if not isinstance(part_list, list):
                continue
            if key not in merged:
                merged[key] = []
            for part in part_list:
                part_path = os.path.join(directory, part)
                try:
                    with open(part_path, "r", encoding="utf-8") as fh:
                        part_data = json.load(fh)
                except (OSError, ValueError) as err:
                    raise EnumError(
                        f'[enums] "{env_var_name}" — parça okunamadı: "{part_path}". Hata: {err}'
                    ) from err
                value = part_data.get(key)
                if isinstance(value, list):
                    merged[key].extend(value)
                elif isinstance(value, dict):
                    if not isinstance(merged[key], dict):
                        merged[key] = {}
                    _merge_object(merged[key], value, part, env_var_name)

    return merged


def _merge_part(target: dict, source: dict, part_name: str, env_var_name: str) -> None:
    for key, value in source.items():
        if isinstance(value, list):
            if key not in target:
                target[key] = []
            target[key].extend(value)
        elif isinstance(value, dict):
            if key not in target:
                target[key] = {}
            _merge_object(target[key], value, part_name, env_var_name)


def _merge_object(target: dict, source: dict, part_name: str, env_var_name: str) -> None:
    for k, v in source.items():
        if k in target:
            raise EnumError(
                f'[enums] "{env_var_name}" — "{k}" birden fazla parçada: {part_name}'
            )
        target[k] = v

ENUM_MAPS: dict = load_json_registry("ENUM_MAPS_PATH")

if (
    not isinstance(ENUM_MAPS, dict)
    or ENUM_MAPS.get("enums") is None
    or ENUM_MAPS.get("columns") is None
):
    raise EnumError('[enums] enum_maps.json "enums" ve "columns" alanlarını içermeli.')

# { enumName: { code(str): LABEL } } — JSON'daki ham hali.
ENUM_LABELS: dict[str, dict[str, str]] = ENUM_MAPS["enums"]

# { enumName: { LABEL: code(int) } } — forward map. Yükleme sırasında doğrulanır:
# kodlar tamsayı, label'lar benzersiz. Sıra JS ile aynıdır (kod artan).
ENUM_DEFINITIONS: dict[str, dict[str, int]] = {}
for _enum_name, _codes in ENUM_LABELS.items():
    _forward: dict[str, int] = {}
    for _code in js_key_order(list(_codes.keys())):
        _label = _codes[_code]
        _n = _js_integer(_code)
        if _n is None:
            raise EnumError(f'[enums] "{_enum_name}" enum\'unda tamsayı olmayan kod: "{_code}".')
        if _label in _forward:
            raise EnumError(f'[enums] "{_enum_name}" enum\'unda tekrar eden label: "{_label}".')
        _forward[_label] = _n
    ENUM_DEFINITIONS[_enum_name] = _forward
