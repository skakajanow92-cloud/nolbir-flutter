/**
 * ==============================================================================
 * PERMIT TYPES (Node.js tarafı) — kaynak: permit_type_map.json
 * ------------------------------------------------------------------------------
 * permit_type = kurumun resmi makamdan aldığı izin/ruhsat TÜRÜ (ülkeden
 * bağımsız kod). Kod <-> label çevirisi için enum_maps.permit_type kullanılır
 * (index.js: toLabel/toValue('permit_type', ...)); bu dosya üst-veriyi taşır:
 * scope, issuer_kind, has_expiry, required_by_licenses ve
 * category_permit_overrides.
 *
 * Gerekli ortam değişkeni: PERMIT_TYPE_MAP_PATH
 * ==============================================================================
 */

const { loadJsonRegistry } = require('./definitions.js');

const PERMIT_MAP = loadJsonRegistry('PERMIT_TYPE_MAP_PATH');

const PERMIT_TYPES_BY_KEY = Object.fromEntries(PERMIT_MAP.permit_types.map((p) => [p.key, p]));
const PERMIT_TYPES_BY_CODE = Object.fromEntries(PERMIT_MAP.permit_types.map((p) => [p.code, p]));

/** Kategori yaprağı key'i -> lisans izninden farklı/ek gereken TEK izin türü key'i. */
const CATEGORY_PERMIT_OVERRIDES = PERMIT_MAP.category_permit_overrides;

function getPermitType(keyOrCode) {
  const p = typeof keyOrCode === 'number' ? PERMIT_TYPES_BY_CODE[keyOrCode] : PERMIT_TYPES_BY_KEY[keyOrCode];
  if (!p) throw new Error(`[permitTypes] Tanımsız permit_type: ${keyOrCode}`);
  return p;
}

function getAllPermitTypes() {
  return PERMIT_MAP.permit_types.map((p) => ({ ...p }));
}

/** scope: 'INSTITUTION' | 'BRANCH' | 'BOTH' */
function getPermitScope(keyOrCode) {
  return getPermitType(keyOrCode).scope;
}

/** Kategori için ek izin gerekiyorsa permit key'i, yoksa null. */
function getCategoryPermitOverride(categoryKey) {
  return CATEGORY_PERMIT_OVERRIDES[categoryKey] || null;
}

module.exports = {
  PERMIT_TYPES_BY_KEY,
  PERMIT_TYPES_BY_CODE,
  CATEGORY_PERMIT_OVERRIDES,
  getPermitType,
  getAllPermitTypes,
  getPermitScope,
  getCategoryPermitOverride,
};
