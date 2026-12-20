const fp = require('fastify-plugin');
const {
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
} = require('../enums/index.js');
const licenses = require('../enums/licenseTypes.js');
const categories = require('../enums/categoryCodes.js');
const permits = require('../enums/permitTypes.js');

/**
 * Fastify plugin: `fastify.enums` decorator'ı ekler.
 * Böylece her route handler'ında import tekrarı yapmadan
 * `fastify.enums.decodeRow(...)` şeklinde kullanılabilir.
 *
 * Kayıt (server.js -> Bölüm 2, GLOBAL ALTYAPI VE SERVİSLER):
 *   fastify.register(require('./src/plugins/enum-mapper'));
 *
 * YENİ MİMARİ (enum_maps.json):
 *  - app_id kavramı YOK. license_type ve business_category (category_code
 *    kolonları) artık düz, global enum'lardır ve diğer enum'lar gibi
 *    columnMap ("columns") üzerinden OTOMATİK çözülür:
 *      fastify.enums.decodeRow('institution_licenses', row)
 *      fastify.enums.decodeRow('listings', row)
 *      fastify.enums.encodeRow('ratings', body)
 *  - NOT: aynı kolon adı tabloya göre farklı enum'a gidebilir
 *    (tax_rates_and_rules.category_code -> tax_category), bu yüzden
 *    decode/encode HER ZAMAN tablo adıyla yapılır.
 *  - licenseTypes / categoryCodes / permitTypes alt nesneleri artık satır
 *    çevirmez; registry'deki ÜST-VERİYİ (grup, izin, kısıt) sunar.
 *    toLabel/toValue kısayolları app_id almaz.
 */
async function enumMapperPlugin(fastify, _opts) {
  fastify.decorate('enums', {
    toLabel,
    toValue,
    toLabels, // smallint[] kolonlar için
    toValues,
    decodeRow,
    decodeRows,
    encodeRow,
    enumSchema,
    enumArraySchema,
    definitions: ENUM_DEFINITIONS,

    // license_type (institution_licenses, worker_permission_catalog.required_license_type ...)
    licenseTypes: {
      toLabel: (code) => toLabel('license_type', code),
      toValue: (key) => toValue('license_type', key),
      get: licenses.getLicense,
      list: licenses.getAllLicenses,
      listByGroup: licenses.getLicensesByGroup,
      groups: licenses.LICENSE_GROUPS,
      baselinePermits: licenses.BASELINE_PERMITS,
      platformBootstrapOrder: licenses.PLATFORM_BOOTSTRAP_ORDER,
      isExclusive: licenses.isExclusive,
      exclusiveScope: licenses.getExclusiveScope,
      isRegulated: licenses.isRegulated,
      requiredPermitKeys: licenses.getRequiredPermitKeys,
      detailTables: licenses.getDetailTables,
    },

    // business_category (listings, ratings, *_reputations, commission_rules,
    // institution_operating_rules, category_country_rules ... -> category_code)
    categoryCodes: {
      toLabel: (code) => toLabel('business_category', code),
      toValue: (key) => toValue('business_category', key),
      ALL: categories.ALL_CATEGORIES, // 0
      ALL_LABEL: ALL_CATEGORIES_LABEL,
      get: categories.getCategory,
      getGroup: categories.getGroup,
      groupCodeOf: categories.getGroupCode,
      groupOf: categories.getGroupOfCategory,
      listGroups: categories.getAllGroups,
      listForGroup: categories.getCategoriesForGroup,
      isLeaf: categories.isLeafCode,
      isGroup: categories.isGroupCode,
      isRestricted: categories.isRestricted,
      licensesAllowedFor: categories.getLicensesAllowedForCategory,
      canLicensesSell: categories.canLicensesSellCategory,
      requiredPermitFor: categories.getRequiredPermitForCategory,
    },

    // permit_type (institution_business_permits, category_country_rules.required_permit_type)
    permitTypes: {
      toLabel: (code) => toLabel('permit_type', code),
      toValue: (key) => toValue('permit_type', key),
      get: permits.getPermitType,
      list: permits.getAllPermitTypes,
      scope: permits.getPermitScope,
      categoryOverride: permits.getCategoryPermitOverride,
    },
  });
}

module.exports = fp(enumMapperPlugin, { name: 'enum-mapper' });