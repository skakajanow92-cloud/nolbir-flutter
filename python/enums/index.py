"""
nodejs/src/enums/index.js'in BİREBİR karşılığı: kod <-> label çevirisi,
satır decode/encode ve JSON Schema üreticileri.
"""

from __future__ import annotations

from typing import Any, Iterable, Mapping

from .column_map import ARRAY_COLUMNS, TABLE_ENUM_COLUMNS
from .definitions import ENUM_DEFINITIONS, ENUM_LABELS, EnumError, code_key

# Özel değerler: kod uzayında enum satırı olmayan ama anlamı olan değerler.
# business_category: 0 / NULL = "tüm kategoriler" (business_category_map.json
# kuralı). 0 hiçbir zaman yaprak kod değildir; ama komisyon / imtiyaz / işletme
# kuralı gibi tablolarda "hepsi" anlamında DB'ye yazılabilir.
ALL_CATEGORIES_LABEL = "ALL_CATEGORIES"
SPECIAL_VALUES: dict[str, dict[str, str]] = {
    "business_category": {"0": ALL_CATEGORIES_LABEL},
}
SPECIAL_LABELS: dict[str, dict[str, int]] = {
    enum_name: {label: int(value) for value, label in m.items()}
    for enum_name, m in SPECIAL_VALUES.items()
}


def _assert_enum(enum_name: str) -> None:
    if enum_name not in ENUM_DEFINITIONS:
        raise EnumError(
            f'[enums] Tanımsız enum: "{enum_name}". enum_maps.json "enums" alanını kontrol et.'
        )


def to_label(enum_name: str, numeric_value: Any) -> str | None:
    """
    DB'den gelen numeric değeri string label'a çevirir.
    to_label('rating_status', 1) -> 'ACTIVE'
    to_label('business_category', 1702) -> kategori key'i
    """
    if numeric_value is None:
        return None
    _assert_enum(enum_name)
    key = code_key(numeric_value)
    label = ENUM_LABELS[enum_name].get(key)
    if label is not None:
        return label
    special = SPECIAL_VALUES.get(enum_name, {}).get(key)
    if special is not None:
        return special
    # Şemada olmayan değer DB'ye kaçmışsa sessizce yutma.
    raise EnumError(f'[enums] "{enum_name}" enum\'unda {key} değeri tanımlı değil.')


def to_value(enum_name: str, label: Any) -> int | None:
    """API'den gelen string label'ı DB'ye yazılacak smallint değere çevirir."""
    if label is None:
        return None
    _assert_enum(enum_name)
    definition = ENUM_DEFINITIONS[enum_name]
    value = definition.get(label) if isinstance(label, str) else None
    if value is not None:
        return value
    special = SPECIAL_LABELS.get(enum_name, {}).get(label) if isinstance(label, str) else None
    if special is not None:
        return special
    valid = list(definition.keys())
    if len(valid) > 40:
        preview = f"{', '.join(valid[:40])} … (+{len(valid) - 40})"
    else:
        preview = ", ".join(valid)
    raise EnumError(
        f'[enums] "{enum_name}" enum\'unda "{label}" adında bir değer yok. Geçerli değerler: {preview}'
    )


def to_labels(enum_name: str, numeric_values: Iterable[Any] | None) -> list[str | None] | None:
    """Dizi kolonlar (smallint[]) için eleman bazlı çeviri. None korunur."""
    if numeric_values is None:
        return None
    return [to_label(enum_name, v) for v in numeric_values]


def to_values(enum_name: str, labels: Iterable[Any] | None) -> list[int | None] | None:
    if labels is None:
        return None
    return [to_value(enum_name, label) for label in labels]


def decode_row(table_name: str, row: Mapping[str, Any] | None) -> dict[str, Any] | None:
    """
    OKUMA: DB satırını, tabloya ait enum kolonlarını numeric -> label çevirerek
    döndürür. Orijinal satırı mutate etmez. Dizi kolonlar eleman bazında çevrilir.
    """
    if row is None:
        return row
    enum_columns = TABLE_ENUM_COLUMNS.get(table_name)
    if not enum_columns:
        return row  # JS ile aynı: eşleme yoksa aynı nesne döner

    result = dict(row)
    for column, enum_name in enum_columns.items():
        if column not in result:
            continue
        if f"{table_name}.{column}" in ARRAY_COLUMNS:
            result[column] = to_labels(enum_name, result[column])
        else:
            result[column] = to_label(enum_name, result[column])
    return result


def decode_rows(table_name: str, rows: Iterable[Mapping[str, Any]] | None) -> list[dict[str, Any] | None]:
    return [decode_row(table_name, r) for r in (rows or [])]


def encode_row(table_name: str, payload: Mapping[str, Any] | None) -> dict[str, Any] | None:
    """
    YAZMA: body/DTO'daki label'ları INSERT/UPDATE öncesi smallint'e çevirir.
    encode_row('institution_licenses', {'license_type': 'BANKING', ...})
    """
    if payload is None:
        return payload
    enum_columns = TABLE_ENUM_COLUMNS.get(table_name)
    if not enum_columns:
        return payload

    result = dict(payload)
    for column, enum_name in enum_columns.items():
        if column not in result:
            continue
        if f"{table_name}.{column}" in ARRAY_COLUMNS:
            result[column] = to_values(enum_name, result[column])
        else:
            result[column] = to_value(enum_name, result[column])
    return result


def enum_schema(enum_name: str) -> dict[str, Any]:
    """
    JSON Schema (pydantic / OpenAPI) için string enum şeması.
    Not: business_category 523 değer içerir; OpenAPI çıktısı büyük olur.
    """
    _assert_enum(enum_name)
    values = list(ENUM_DEFINITIONS[enum_name].keys())
    if enum_name in SPECIAL_LABELS:
        values.extend(SPECIAL_LABELS[enum_name].keys())
    return {"type": "string", "enum": values}


def enum_array_schema(enum_name: str) -> dict[str, Any]:
    """smallint[] kolonlar için: { type:'array', items: enum_schema(...) }"""
    return {"type": "array", "items": enum_schema(enum_name)}
