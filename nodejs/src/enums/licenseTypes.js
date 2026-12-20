/**
 * ==============================================================================
 * LICENSE TYPES (Node.js tarafı) — kaynak: license_map.json
 * ------------------------------------------------------------------------------
 * ESKİDEN: app_id + code -> key. ŞİMDİ: license_type TEK global enum; app_id
 * yok. Kod <-> label çevirisi için enum_maps.license_type kullanılır:
 *   toLabel('license_type', 10)       -> 'BANKING'
 *   toValue('license_type', 'BANKING') -> 10
 *   decodeRow('institution_licenses', row)   // license_type otomatik çevrilir
 * Bu dosya license_map.json'daki ÜST-VERİYİ sunar: grup, münhasırlık, gereken
 * izin türleri (permits), ilan detay tabloları (detail), regulated bayrağı.
 *
 * license_type ("bu KURUM ne tür işletme") ile business_category ("ne
 * satılıyor") birbirine karışmaz; ilişki categoryCodes.js'te.
 *
 * Gerekli ortam değişkeni: LICENSE_MAP_PATH
 * ==============================================================================
 */

const { loadJsonRegistry } = require('./definitions.js');

const LICENSE_MAP = loadJsonRegistry('LICENSE_MAP_PATH');

const LICENSES_BY_KEY = Object.fromEntries(LICENSE_MAP.licenses.map((l) => [l.key, l]));
const LICENSES_BY_CODE = Object.fromEntries(LICENSE_MAP.licenses.map((l) => [l.code, l]));

/** Her kurumun lisansından bağımsız sahip olması gereken izin türleri (key). */
const BASELINE_PERMITS = LICENSE_MAP.baseline_permits;

/** Kurulumda sırayla verilen platform lisansları (key). */
const PLATFORM_BOOTSTRAP_ORDER = LICENSE_MAP.platform_bootstrap.order;

/** { GROUP_KEY: 'açıklama' } */
const LICENSE_GROUPS = LICENSE_MAP.groups;

function getLicense(keyOrCode) {
  const l = typeof keyOrCode === 'number' ? LICENSES_BY_CODE[keyOrCode] : LICENSES_BY_KEY[keyOrCode];
  if (!l) throw new Error(`[licenseTypes] Tanımsız license_type: ${keyOrCode}`);
  return l;
}

/** Tüm lisanslar (dropdown/select için). */
function getAllLicenses() {
  return LICENSE_MAP.licenses.map((l) => ({ ...l }));
}

function getLicensesByGroup(group) {
  return LICENSE_MAP.licenses.filter((l) => l.group === group).map((l) => ({ ...l }));
}

/** PLATFORM lisansları (code 0-2) münhasırdır; exclusive_scope: GLOBAL | PER_COUNTRY. */
function isExclusive(keyOrCode) {
  return getLicense(keyOrCode).is_exclusive === true;
}

function getExclusiveScope(keyOrCode) {
  const l = getLicense(keyOrCode);
  return l.is_exclusive ? l.exclusive_scope || null : null;
}

function isRegulated(keyOrCode) {
  return getLicense(keyOrCode).regulated === true;
}

/**
 * Verilen lisanslar için doğrulanması gereken izin türleri (key):
 * baseline + regulated lisansların permits'i. (regulated=false lisanslarda
 * yalnızca baseline gerekir.) Belge doğrulaması (VERIFIED, süresi dolmamış)
 * bu fonksiyonun kapsamı dışındadır — yalnızca "hangi türler" listesini verir.
 */
function getRequiredPermitKeys(licenseKeysOrCodes) {
  const required = new Set(BASELINE_PERMITS);
  for (const lic of licenseKeysOrCodes || []) {
    const l = getLicense(lic);
    if (l.regulated) for (const p of l.permits) required.add(p);
  }
  return [...required];
}

/** İlan detay tabloları (Mongo/SQL referansı) — birden çok lisans için birleşim. */
function getDetailTables(licenseKeysOrCodes) {
  const out = new Set();
  for (const lic of licenseKeysOrCodes || []) for (const d of getLicense(lic).detail) out.add(d);
  return [...out];
}

module.exports = {
  LICENSES_BY_KEY,
  LICENSES_BY_CODE,
  LICENSE_GROUPS,
  BASELINE_PERMITS,
  PLATFORM_BOOTSTRAP_ORDER,
  getLicense,
  getAllLicenses,
  getLicensesByGroup,
  isExclusive,
  getExclusiveScope,
  isRegulated,
  getRequiredPermitKeys,
  getDetailTables,
};
