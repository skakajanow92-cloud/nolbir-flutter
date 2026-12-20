"""
nodejs/src/plugins/enum-mapper.js'in karşılığı: `fastify.enums` yerine
`enums` ad alanı (aynı yapı, snake_case isimlerle).

Kullanım:
    from plugins.enum_mapper import enums
    enums.decode_row('listings', row)
    enums.license_types.is_regulated('BANKING')
    enums.category_codes.can_licenses_sell(['BANKING'], 'DEMAND_DEPOSIT')

FastAPI'de Fastify decorator'ına denk düşen kayıt (opsiyonel):
    from plugins.enum_mapper import register
    register(app)   # -> app.state.enums
"""

from __future__ import annotations

from types import SimpleNamespace

from enums import category_codes as categories
from enums import license_types as licenses
from enums import permit_types as permits
from enums.definitions import ENUM_DEFINITIONS
from enums.index import (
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

enums = SimpleNamespace(
    to_label=to_label,
    to_value=to_value,
    to_labels=to_labels,  # smallint[] kolonlar için
    to_values=to_values,
    decode_row=decode_row,
    decode_rows=decode_rows,
    encode_row=encode_row,
    enum_schema=enum_schema,
    enum_array_schema=enum_array_schema,
    definitions=ENUM_DEFINITIONS,
    # license_type (institution_licenses, worker_permission_catalog.required_license_type ...)
    license_types=SimpleNamespace(
        to_label=lambda code: to_label("license_type", code),
        to_value=lambda key: to_value("license_type", key),
        get=licenses.get_license,
        list=licenses.get_all_licenses,
        list_by_group=licenses.get_licenses_by_group,
        groups=licenses.LICENSE_GROUPS,
        baseline_permits=licenses.BASELINE_PERMITS,
        platform_bootstrap_order=licenses.PLATFORM_BOOTSTRAP_ORDER,
        is_exclusive=licenses.is_exclusive,
        exclusive_scope=licenses.get_exclusive_scope,
        is_regulated=licenses.is_regulated,
        required_permit_keys=licenses.get_required_permit_keys,
        detail_tables=licenses.get_detail_tables,
    ),
    # business_category (listings, ratings, *_reputations, commission_rules, ...)
    category_codes=SimpleNamespace(
        to_label=lambda code: to_label("business_category", code),
        to_value=lambda key: to_value("business_category", key),
        ALL=categories.ALL_CATEGORIES,  # 0
        ALL_LABEL=ALL_CATEGORIES_LABEL,
        get=categories.get_category,
        get_group=categories.get_group,
        group_code_of=categories.get_group_code,
        group_of=categories.get_group_of_category,
        list_groups=categories.get_all_groups,
        list_for_group=categories.get_categories_for_group,
        is_leaf=categories.is_leaf_code,
        is_group=categories.is_group_code,
        is_restricted=categories.is_restricted,
        licenses_allowed_for=categories.get_licenses_allowed_for_category,
        can_licenses_sell=categories.can_licenses_sell_category,
        required_permit_for=categories.get_required_permit_for_category,
    ),
    # permit_type (institution_business_permits, category_country_rules.required_permit_type)
    permit_types=SimpleNamespace(
        to_label=lambda code: to_label("permit_type", code),
        to_value=lambda key: to_value("permit_type", key),
        get=permits.get_permit_type,
        list=permits.get_all_permit_types,
        scope=permits.get_permit_scope,
        category_override=permits.get_category_permit_override,
    ),
)


def register(app) -> None:
    """FastAPI uygulamasına `app.state.enums` olarak ekler."""
    app.state.enums = enums
