/**
 * ==============================================================================
 * COLUMN -> ENUM EŞLEME TABLOSU (Node.js tarafı)
 * ------------------------------------------------------------------------------
 * Veri enum_maps.json içindeki "columns" alanından gelir (artık ayrı bir
 * columnMap.json yok). Python tarafı da aynı dosyayı okur.
 *
 * Format: { "tablo.kolon": "enum_adı" }
 *
 * NOT: Aynı kolon adı tabloya göre FARKLI enum'a gidebilir. Örn.
 *   tax_rates_and_rules.category_code -> tax_category
 *   ratings.category_code             -> business_category
 * Bu yüzden decode/encode her zaman TABLO ADIYLA yapılmalıdır.
 * ==============================================================================
 */

const { ENUM_MAPS, ENUM_DEFINITIONS } = require('./definitions.js');

const COLUMN_ENUM_MAP = ENUM_MAPS.columns;

// Fail-fast: columns içinde tanımsız enum'a işaret eden satır varsa süreç
// başlarken yakala (çalışma anında satır satır patlamasın).
const unknown = Object.entries(COLUMN_ENUM_MAP)
  .filter(([, enumName]) => !ENUM_DEFINITIONS[enumName])
  .map(([col, enumName]) => `${col} -> ${enumName}`);
if (unknown.length > 0) {
  throw new Error(`[enums] columns içinde tanımsız enum'a işaret eden kolonlar: ${unknown.join(', ')}`);
}

/**
 * Tabloya göre ters index: { tablo: { kolon: enumName } }.
 * Registry'de tutulmaz; her süreç kendi runtime'ında üretir.
 */
const TABLE_ENUM_COLUMNS = Object.entries(COLUMN_ENUM_MAP).reduce(
  (acc, [tableColumn, enumName]) => {
    const [table, column] = tableColumn.split('.');
    if (!acc[table]) acc[table] = {};
    acc[table][column] = enumName;
    return acc;
  },
  {}
);

/**
 * smallint[] (dizi) kolonlar. DB'den number[] döner, her eleman ayrı
 * decode/encode edilir. Şu an: sync_routing_rules.target_systems,
 * sync_outbox.target_systems. Yeni dizi kolon eklenirse buraya yaz
 * (JSON'da dizi işareti yok).
 */
const ARRAY_COLUMNS = new Set([
  'sync_routing_rules.target_systems',
  'sync_outbox.target_systems',
]);

module.exports = { COLUMN_ENUM_MAP, TABLE_ENUM_COLUMNS, ARRAY_COLUMNS };
