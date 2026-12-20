const { ENUM_DEFINITIONS, ENUM_LABELS } = require('./definitions.js');
const { TABLE_ENUM_COLUMNS, ARRAY_COLUMNS } = require('./columnMap.js');

/**
 * Özel değerler: kod uzayında enum satırı olmayan ama anlamı olan değerler.
 * business_category: 0 / NULL = "tüm kategoriler" (business_category_map.json
 * kuralı). 0 hiçbir zaman yaprak kod değildir; ama komisyon / imtiyaz / işletme
 * kuralı gibi tablolarda "hepsi" anlamında DB'ye yazılabilir.
 */
const ALL_CATEGORIES_LABEL = 'ALL_CATEGORIES';
const SPECIAL_VALUES = {
  business_category: { 0: ALL_CATEGORIES_LABEL },
};
const SPECIAL_LABELS = Object.fromEntries(
  Object.entries(SPECIAL_VALUES).map(([enumName, m]) => [
    enumName,
    Object.fromEntries(Object.entries(m).map(([v, l]) => [l, Number(v)])),
  ])
);

function assertEnum(enumName) {
  if (!ENUM_DEFINITIONS[enumName]) {
    throw new Error(`[enums] Tanımsız enum: "${enumName}". enum_maps.json "enums" alanını kontrol et.`);
  }
}

/**
 * DB'den gelen numeric değeri string label'a çevirir.
 * Örn: toLabel('rating_status', 1) -> 'PUBLISHED'
 *      toLabel('business_category', 1702) -> kategori key'i (app_id GEREKMEZ)
 */
function toLabel(enumName, numericValue) {
  if (numericValue === null || numericValue === undefined) return null;
  assertEnum(enumName);
  const label = ENUM_LABELS[enumName][numericValue];
  if (label !== undefined) return label;
  const special = SPECIAL_VALUES[enumName] && SPECIAL_VALUES[enumName][numericValue];
  if (special !== undefined) return special;
  // Şemada olmayan değer DB'ye kaçmışsa sessizce yutma.
  throw new Error(`[enums] "${enumName}" enum'unda ${numericValue} değeri tanımlı değil.`);
}

/**
 * API'den gelen string label'ı DB'ye yazılacak smallint değere çevirir.
 * Örn: toValue('rating_status', 'PUBLISHED') -> 1
 */
function toValue(enumName, label) {
  if (label === null || label === undefined) return null;
  assertEnum(enumName);
  const def = ENUM_DEFINITIONS[enumName];
  const value = def[label];
  if (value !== undefined) return value;
  const special = SPECIAL_LABELS[enumName] && SPECIAL_LABELS[enumName][label];
  if (special !== undefined) return special;
  const valid = Object.keys(def);
  const preview = valid.length > 40 ? `${valid.slice(0, 40).join(', ')} … (+${valid.length - 40})` : valid.join(', ');
  throw new Error(`[enums] "${enumName}" enum'unda "${label}" adında bir değer yok. Geçerli değerler: ${preview}`);
}

/** Dizi kolonlar (smallint[]) için eleman bazlı çeviri. null/undefined korunur. */
function toLabels(enumName, numericValues) {
  if (numericValues === null || numericValues === undefined) return null;
  return numericValues.map((v) => toLabel(enumName, v));
}
function toValues(enumName, labels) {
  if (labels === null || labels === undefined) return null;
  return labels.map((l) => toValue(enumName, l));
}

/**
 * OKUMA: pg satırını, tabloya ait enum kolonlarını numeric -> label çevirerek
 * döndürür. Orijinal satırı mutate etmez. Dizi kolonlar eleman bazında çevrilir.
 */
function decodeRow(tableName, row) {
  if (!row) return row;
  const enumColumns = TABLE_ENUM_COLUMNS[tableName];
  if (!enumColumns) return row;

  const result = { ...row };
  for (const [column, enumName] of Object.entries(enumColumns)) {
    if (!Object.prototype.hasOwnProperty.call(result, column)) continue;
    result[column] = ARRAY_COLUMNS.has(`${tableName}.${column}`)
      ? toLabels(enumName, result[column])
      : toLabel(enumName, result[column]);
  }
  return result;
}

function decodeRows(tableName, rows) {
  return (rows || []).map((r) => decodeRow(tableName, r));
}

/**
 * YAZMA: body/DTO'daki label'ları INSERT/UPDATE öncesi smallint'e çevirir.
 * Örn: encodeRow('institution_licenses', { license_type: 'BANKING', ... })
 */
function encodeRow(tableName, payload) {
  if (!payload) return payload;
  const enumColumns = TABLE_ENUM_COLUMNS[tableName];
  if (!enumColumns) return payload;

  const result = { ...payload };
  for (const [column, enumName] of Object.entries(enumColumns)) {
    if (!Object.prototype.hasOwnProperty.call(result, column)) continue;
    result[column] = ARRAY_COLUMNS.has(`${tableName}.${column}`)
      ? toValues(enumName, result[column])
      : toValue(enumName, result[column]);
  }
  return result;
}

/**
 * Fastify response/body JSON Schema'sı için string enum şeması.
 * Not: business_category 523 değer içerir; Swagger çıktısı büyük olur.
 */
function enumSchema(enumName) {
  assertEnum(enumName);
  const values = Object.keys(ENUM_DEFINITIONS[enumName]);
  if (SPECIAL_LABELS[enumName]) values.push(...Object.keys(SPECIAL_LABELS[enumName]));
  return { type: 'string', enum: values };
}

/** smallint[] kolonlar için: { type:'array', items: enumSchema(...) } */
function enumArraySchema(enumName) {
  return { type: 'array', items: enumSchema(enumName) };
}

module.exports = {
  toLabel,
  toValue,
  toLabels,
  toValues,
  decodeRow,
  decodeRows,
  encodeRow,
  enumSchema,
  enumArraySchema,
  ALL_CATEGORIES_LABEL,
  ENUM_DEFINITIONS,
  TABLE_ENUM_COLUMNS,
};
