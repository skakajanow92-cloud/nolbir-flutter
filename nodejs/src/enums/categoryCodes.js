/**
 * ==============================================================================
 * BUSINESS CATEGORIES (Node.js tarafı) — kaynak: business_category_map.json
 * ------------------------------------------------------------------------------
 * ESKİDEN: categoryCodes.js, app_id + category_code -> key (license_type kod
 * uzayını paylaşıyordu). ŞİMDİ: TEK global enum `business_category` ve
 * kolon adı tabloya göre eşlenir (columnMap). Kod <-> label için:
 *   toLabel('business_category', 101)
 *   decodeRow('listings', row)       // listings.category_code otomatik
 * NOT: category_code kolonu her tabloda business_category DEĞİLDİR
 * (tax_rates_and_rules.category_code -> tax_category). Bu yüzden eski
 * decodeCategoryCodeRow(s) kaldırıldı; decodeRow(tablo, satır) kullan.
 *
 * Kodlar: grup = sıra*100; yaprak = grup+1..98; "Diğer" yaprağı = grup+99.
 * Grubu: code - (code % 100). 0 / NULL = "tüm kategoriler" (yaprak değildir).
 * Her ilan/itibar kaydı TAM BİR yaprak koda bağlanır.
 *
 * Gerekli ortam değişkeni: BUSINESS_CATEGORY_MAP_PATH
 * ==============================================================================
 */

const { loadJsonRegistry } = require('./definitions.js');
const { getLicense } = require('./licenseTypes.js');
const { getCategoryPermitOverride } = require('./permitTypes.js');

const CATEGORY_MAP = loadJsonRegistry('BUSINESS_CATEGORY_MAP_PATH');

const ALL_CATEGORIES = 0;

const GROUPS_BY_KEY = Object.fromEntries(CATEGORY_MAP.groups.map((g) => [g.key, g]));
const GROUPS_BY_CODE = Object.fromEntries(CATEGORY_MAP.groups.map((g) => [g.code, g]));
const CATEGORIES_BY_KEY = Object.fromEntries(CATEGORY_MAP.categories.map((c) => [c.key, c]));
const CATEGORIES_BY_CODE = Object.fromEntries(CATEGORY_MAP.categories.map((c) => [c.code, c]));

/** Bir kodun (yaprak veya grup) grup kodunu döner. */
function getGroupCode(code) {
  return code - (code % 100);
}

function isGroupCode(code) {
  return Boolean(GROUPS_BY_CODE[code]);
}

/** Yaprak mı? (grup kodu ve 0 yaprak değildir.) */
function isLeafCode(code) {
  return Boolean(CATEGORIES_BY_CODE[code]);
}

function getGroup(keyOrCode) {
  const g = typeof keyOrCode === 'number' ? GROUPS_BY_CODE[keyOrCode] : GROUPS_BY_KEY[keyOrCode];
  if (!g) throw new Error(`[categoryCodes] Tanımsız kategori grubu: ${keyOrCode}`);
  return g;
}

function getCategory(keyOrCode) {
  const c = typeof keyOrCode === 'number' ? CATEGORIES_BY_CODE[keyOrCode] : CATEGORIES_BY_KEY[keyOrCode];
  if (!c) throw new Error(`[categoryCodes] Tanımsız kategori yaprağı: ${keyOrCode}`);
  return c;
}

function getAllGroups() {
  return CATEGORY_MAP.groups.map((g) => ({ ...g }));
}

/** Bir gruptaki yapraklar (dropdown için). */
function getCategoriesForGroup(groupKeyOrCode) {
  const g = getGroup(groupKeyOrCode);
  return CATEGORY_MAP.categories.filter((c) => c.group === g.key).map((c) => ({ ...c }));
}

/** Yaprağın ait olduğu grup nesnesi. */
function getGroupOfCategory(keyOrCode) {
  return getGroup(getCategory(keyOrCode).group);
}

function isRestricted(keyOrCode) {
  return getCategory(keyOrCode).restricted === true;
}

/** Kategoriyi satabilen lisans key'leri (grubun licenses listesi). */
function getLicensesAllowedForCategory(keyOrCode) {
  return [...getGroupOfCategory(keyOrCode).licenses];
}

/**
 * Satıcı kurumun lisansları arasında kategorinin grubuna izinli en az bir
 * lisans var mı? (Yoksa ilan yayınlanamaz.) Ülke kuralı (category_country_rules)
 * ve izin doğrulaması ayrıca DB tarafında kontrol edilir.
 */
function canLicensesSellCategory(sellerLicenseKeysOrCodes, categoryKeyOrCode) {
  const allowed = new Set(getLicensesAllowedForCategory(categoryKeyOrCode));
  return (sellerLicenseKeysOrCodes || []).some((l) => allowed.has(getLicense(l).key));
}

/** Kategori için lisans izninden farklı/ek gereken izin türü key'i (yoksa null). */
function getRequiredPermitForCategory(keyOrCode) {
  return getCategoryPermitOverride(getCategory(keyOrCode).key);
}

module.exports = {
  ALL_CATEGORIES,
  getGroupCode,
  isGroupCode,
  isLeafCode,
  getGroup,
  getCategory,
  getAllGroups,
  getCategoriesForGroup,
  getGroupOfCategory,
  isRestricted,
  getLicensesAllowedForCategory,
  canLicensesSellCategory,
  getRequiredPermitForCategory,
};
