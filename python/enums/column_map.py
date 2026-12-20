"""
==============================================================================
COLUMN -> ENUM EŞLEME TABLOSU (Python tarafı)
------------------------------------------------------------------------------
nodejs/src/enums/columnMap.js'in BİREBİR karşılığı.

Veri enum_maps.json içindeki "columns" alanından gelir. Format:
  { "tablo.kolon": "enum_adı" }

NOT: Aynı kolon adı tabloya göre FARKLI enum'a gidebilir. Örn.
  tax_rates_and_rules.category_code -> tax_category
  ratings.category_code             -> business_category
Bu yüzden decode/encode her zaman TABLO ADIYLA yapılmalıdır.
==============================================================================
"""

from __future__ import annotations

from .definitions import ENUM_DEFINITIONS, ENUM_MAPS, EnumError

COLUMN_ENUM_MAP: dict[str, str] = ENUM_MAPS["columns"]

# Fail-fast: columns içinde tanımsız enum'a işaret eden satır varsa süreç
# başlarken yakala (çalışma anında satır satır patlamasın).
_unknown = [
    f"{col} -> {enum_name}"
    for col, enum_name in COLUMN_ENUM_MAP.items()
    if enum_name not in ENUM_DEFINITIONS
]
if _unknown:
    raise EnumError(
        f"[enums] columns içinde tanımsız enum'a işaret eden kolonlar: {', '.join(_unknown)}"
    )

# Tabloya göre ters index: { tablo: { kolon: enumName } }.
# Registry'de tutulmaz; her süreç kendi runtime'ında üretir.
TABLE_ENUM_COLUMNS: dict[str, dict[str, str]] = {}
for _table_column, _enum_name in COLUMN_ENUM_MAP.items():
    _parts = _table_column.split(".")
    _table = _parts[0]
    _column = _parts[1] if len(_parts) > 1 else "undefined"  # JS destructuring davranışı
    TABLE_ENUM_COLUMNS.setdefault(_table, {})[_column] = _enum_name

# smallint[] (dizi) kolonlar. DB'den list[int] döner, her eleman ayrı
# decode/encode edilir. Yeni dizi kolon eklenirse buraya yaz (JSON'da dizi işareti yok).
ARRAY_COLUMNS: frozenset[str] = frozenset(
    {
        "sync_routing_rules.target_systems",
        "sync_outbox.target_systems",
    }
)
