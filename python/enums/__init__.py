"""
Nolbir ortak enum katmanı (Python). nodejs/src/enums/index.js ile aynı
dışa aktarımları sağlar:

    from enums import decode_row, encode_row, to_label, to_value
    from enums import license_types, category_codes, permit_types

NOT: Bu paket import edilirken registry JSON'ları okunur; ortam değişkenleri
(ENUM_MAPS_PATH, LICENSE_MAP_PATH, BUSINESS_CATEGORY_MAP_PATH,
PERMIT_TYPE_MAP_PATH) önceden yüklenmiş olmalıdır (load_dotenv sonrası import).
"""

from . import category_codes, license_types, permit_types
from .column_map import ARRAY_COLUMNS, COLUMN_ENUM_MAP, TABLE_ENUM_COLUMNS
from .definitions import ENUM_DEFINITIONS, ENUM_LABELS, ENUM_MAPS, EnumError, load_json_registry
from .index import (
    ALL_CATEGORIES_LABEL,
    decode_row,
    decode_rows,
    encode_row,
    enum_array_schema,
    enum_schema,
    to_label,
    to_labels,
    to_value,
    to_values,
)

__all__ = [
    "ALL_CATEGORIES_LABEL",
    "ARRAY_COLUMNS",
    "COLUMN_ENUM_MAP",
    "ENUM_DEFINITIONS",
    "ENUM_LABELS",
    "ENUM_MAPS",
    "EnumError",
    "TABLE_ENUM_COLUMNS",
    "category_codes",
    "decode_row",
    "decode_rows",
    "encode_row",
    "enum_array_schema",
    "enum_schema",
    "license_types",
    "load_json_registry",
    "permit_types",
    "to_label",
    "to_labels",
    "to_value",
    "to_values",
]
