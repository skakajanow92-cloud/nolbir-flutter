// src/services/genesis_service.js
// Genesis — TMT bazlı, gerçek transferli, hisse otomatik hesaplanan tek komut.
//
// AKIŞ:
//   FAZ 0: Referans veri seed (tüm şirketlerden önce)
//   FAZ 1: Kullanıcılar + cüzdanlar + başlangıç bakiyesi (TMT)
//   FAZ 2: Her şirket — kurum + merkez şube + cüzdanlar + lisanslar + banka + hesap planı + vergi hesabı
//   FAZ 3: Ortaklık + gerçek transfer (kullanıcı cüzdanı → kurum cüzdanı) + katkı + hisse
//   FAZ 4: Açılış yevmiyesi + fixed_asset_documents + fixed_asset_valuations + reputation
//   FAZ 6: Finalizasyon + genesis_audit_log
//
// KURALLAR:
//   - Sermaye SADECE TMT (4). SAP (0) sanal, sermaye olamaz.
//   - Katkı = kullanıcı bakiyesi × contribution_percentage
//   - Hisse = katkı / şirket toplam katkı (config'te share_percentage YOK)
//   - Her şey idempotent.

const fs = require('fs');
const path = require('path');
const bcrypt = require('bcrypt');
const crypto = require('crypto');

const BCRYPT_ROUNDS = 12;
const CAPITAL_CURRENCY = 4;  // TMT — sermaye para birimi (zorunlu)

// Currency name → code (config'te "TMT" gibi isimlerle yazılır)
const CURRENCY_CODE = { SAP: 0, USD: 1, EUR: 2, TRY: 3, TMT: 4 };

// Standart hesap planı (tüm şirketler için aynı)
const STANDARD_CHART_OF_ACCOUNTS = [
    ['1000', 'Kassa / Nakit', 0],
    ['1010', 'Bankadaky hasap / Bank Account', 0],
    ['1020', 'Harytlar we hyzmatlar / Inventory', 0],
    ['1030', 'Esasy serişdeler / Fixed Assets', 0],
    ['1040', 'Debitor bergiler / AR', 0],
    ['2000', 'Kreditor bergiler / AP', 1],
    ['2010', 'Salgyt bergileri / Tax Payable', 1],
    ['2020', 'Iş haky bergileri / Payroll Payable', 1],
    ['3000', 'Maýa / Capital', 2],
    ['3010', 'Paýlanmadyk girdeji / Retained Earnings', 2],
    ['4000', 'Satuvdan girdeji / Sales Revenue', 3],
    ['4010', 'Hyzmat girdejisi / Service Revenue', 3],
    ['5000', 'Iş haky harajatlary / Payroll Expense', 4],
    ['5010', 'Ijarä harajatlary / Rent Expense', 4],
    ['5020', 'Salgyt harajatlary / Tax Expense', 4],
    ['5030', 'Beýleki harajatlary / Other Expenses', 4],
];

const BUCKET_CODE = {
    'media-quarantine': 0, 'media-private': 1, 'media-public': 2,
    'media-hls': 3, 'media-thumbnails': 4,
};

// ------------------------------------------------------------
// Config yükleme + doğrulama
// ------------------------------------------------------------
function loadGenesisConfig(logger) {
    const p = process.env.GENESIS_CONFIG_PATH
        || path.join(process.env.REGISTRY_ROOT || __dirname, '..', '..', '..', 'config', 'genesis.config.json');
    const resolved = path.resolve(process.cwd(), p);
    if (!fs.existsSync(resolved)) {
        throw new Error(`genesis.config.json bulunamadı: ${resolved}`);
    }
    const raw = JSON.parse(fs.readFileSync(resolved, 'utf8'));

    if (!Array.isArray(raw.companies) || raw.companies.length === 0) {
        throw new Error('genesis.config.json: "companies" dizisi boş');
    }
    if (!raw.partners || typeof raw.partners !== 'object') {
        throw new Error('genesis.config.json: "partners" nesnesi zorunlu (email → partner tanımı)');
    }

    // Her şirket rolü benzersiz
    const roles = new Set();
    for (const c of raw.companies) {
        if (!c.role || roles.has(c.role)) {
            throw new Error(`genesis.config.json: geçersiz/yinelenen rol: ${c.role}`);
        }
        roles.add(c.role);
        if (!c.partners || c.partners.length === 0) {
            throw new Error(`${c.role}: "partners" en az 1 ortak içermeli`);
        }
        // Her ortak config'te tanımlı olmalı
        for (const pc of c.partners) {
            if (!raw.partners[pc.email]) {
                throw new Error(`${c.role}: ortak "${pc.email}" partners bölümünde tanımlı değil`);
            }
            if (typeof pc.contribution_percentage !== 'number' ||
                pc.contribution_percentage <= 0 || pc.contribution_percentage > 1) {
                throw new Error(`${c.role} / ${pc.email}: contribution_percentage 0 < x ≤ 1 olmalı`);
            }
        }
    }

    // Her ortak initial_balance TMT içermeli
    for (const [email, p] of Object.entries(raw.partners)) {
        if (!p.initial_balance || !p.initial_balance.TMT) {
            throw new Error(`Ortak "${email}": initial_balance.TMT zorunlu (sermaye sadece TMT)`);
        }
    }

    logger?.info?.({ path: resolved, companies: raw.companies.length, partners: Object.keys(raw.partners).length },
        'genesis.config.json yüklendi');
    return raw;
}

// ------------------------------------------------------------
// Permission catalog yükleme (mevcut kod aynı)
// ------------------------------------------------------------
function loadPermissionCatalog(logger) {
    const registryRoot = process.env.REGISTRY_ROOT || '';
    const screenMapPath = process.env.PERMISSION_SCREEN_MAP_PATH
        || path.join(registryRoot, 'enum_maps', 'permission_screen_map.json');
    const enumMapsPath = process.env.ENUM_MAPS_PATH
        || path.join(registryRoot, 'enum_maps', 'enum_maps.json');
    const licenseMapPath = process.env.LICENSE_MAP_PATH
        || path.join(registryRoot, 'enum_maps', 'license_map.json');

    const licenseCodeByKey = new Map();
    if (fs.existsSync(licenseMapPath)) {
        const lm = JSON.parse(fs.readFileSync(licenseMapPath, 'utf8'));
        for (const lic of (lm.licenses || [])) licenseCodeByKey.set(lic.key, lic.code);
    }

    if (fs.existsSync(screenMapPath)) {
        const raw = JSON.parse(fs.readFileSync(screenMapPath, 'utf8'));
        const moduleByKey = new Map();
        for (const m of (raw.modules || [])) moduleByKey.set(m.key, m);
        const out = new Map();
        for (const perm of (raw.permissions || [])) {
            const mod = moduleByKey.get(perm.module);
            const licenseKeys = mod?.required_licenses_any || [];
            const licenseKey = licenseKeys[0] || null;
            const licenseCode = licenseKey ? (licenseCodeByKey.get(licenseKey) ?? null) : null;
            out.set(perm.code, {
                code: perm.code, key: perm.key,
                screen_key: perm.primary_screen || '/unknown',
                description: perm.name || perm.key,
                license_code: licenseCode,
                is_sensitive: perm.is_sensitive === true,
                is_default_for_employee: perm.is_default_for_employee === true,
            });
        }
        logger?.info?.({ source: 'permission_screen_map.json', count: out.size }, 'permission catalog yüklendi');
        return out;
    }

    if (fs.existsSync(enumMapsPath)) {
        const em = JSON.parse(fs.readFileSync(enumMapsPath, 'utf8'));
        const map = em.enums?.worker_permission_key || {};
        const out = new Map();
        for (const [codeStr, key] of Object.entries(map)) {
            const code = Number(codeStr);
            out.set(code, {
                code, key, screen_key: '/unknown', description: key,
                license_code: 0, is_sensitive: false, is_default_for_employee: false,
            });
        }
        logger?.warn?.({ source: 'enum_maps.json', count: out.size },
            'permission_screen_map.json yok, enum_maps.json\'dan seed ediliyor');
        return out;
    }

    throw new Error('Ne permission_screen_map.json ne enum_maps.json bulundu');
}

// ------------------------------------------------------------
// Role presets yükleme — permission_screen_map.json'ın parts
// listesinden 13_role_presets.json'ı bulup aynı dizinden okur.
// ------------------------------------------------------------
function loadRolePresets(screenMapPath, logger) {
    if (!screenMapPath || !fs.existsSync(screenMapPath)) {
        logger?.warn?.({ screenMapPath }, 'permission_screen_map.json yok, role presets atlanıyor');
        return [];
    }
    const screenMap = JSON.parse(fs.readFileSync(screenMapPath, 'utf8'));
    const partsDir = path.dirname(screenMapPath); // .../enums
    const presetPart = (screenMap.parts || []).find(p => p.endsWith('13_role_presets.json'));
    if (!presetPart) {
        logger?.warn?.('permission_screen_map.json parts içinde 13_role_presets.json yok');
        return [];
    }
    // presetPart: "permission_screens/13_role_presets.json"
    const presetsPath = path.join(partsDir, presetPart);
    if (!fs.existsSync(presetsPath)) {
        throw new Error(`Role presets dosyası bulunamadı: ${presetsPath}`);
    }
    const raw = JSON.parse(fs.readFileSync(presetsPath, 'utf8'));
    logger?.info?.({ path: presetsPath, count: (raw.role_presets || []).length },
        'role_presets yüklendi');
    return raw.role_presets || [];
}

function genesisService(fastify) {
    const pg = () => fastify.pg;
    const log = fastify.log;

    // ============================================================
    // YARDIMCILAR
    // ============================================================
    async function uploadOne(client, part, { ownerUserId, mediaCategory, mimeTypeCode, purpose = null }) {
        if (!part?.buffer || part.buffer.length === 0) {
            throw Object.assign(new Error('Boş dosya'), { statusCode: 400 });
        }
        const bucket = 'media-private';
        const assetId = crypto.randomUUID();
        const safeName = (part.fileName || 'file.pdf').replace(/[^\w.\-]+/g, '_');
        const key = `${ownerUserId}/${assetId}/${safeName}`;
        const contentType = part.mimetype || 'application/pdf';
        const checksum = crypto.createHash('sha256').update(part.buffer).digest('hex');

        await fastify.files.object.put(bucket, key, part.buffer, { contentType });

        const { rows: ma } = await client.query(
            `INSERT INTO nolbir_flutter.media_assets
                (id, owner_user_id, category, purpose, minio_bucket, minio_object_key,
                 mime_type, file_size_bytes, media_status, scan_result, scanned_at,
                 transcoding_status)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, 1, 1, CURRENT_TIMESTAMP, 4)
             RETURNING id`,
            [assetId, ownerUserId, mediaCategory, purpose, BUCKET_CODE[bucket], key,
                mimeTypeCode, part.buffer.length]
        );
        await client.query(
            `INSERT INTO nolbir_flutter.media_asset_storage_refs
                (media_asset_id, storage_backend, bucket_name, object_key, content_type, size_bytes, checksum_sha256)
             VALUES ($1, 'MINIO', $2, $3, $4, $5, $6)`,
            [ma[0].id, bucket, key, contentType, part.buffer.length, checksum]
        );
        return { media_asset_id: ma[0].id, bucket, key, size: part.buffer.length, checksum };
    }

    // ------------------------------------------------------------
    // FAZ 0: Referans veri seed'leri
    // ------------------------------------------------------------
    async function seedSupportedCurrencies(client) {
        await client.query(`
            INSERT INTO nolbir_flutter.supported_currencies
                (currency_code, currency_name, decimal_places, wallet_columns_provisioned, is_active, notes)
            VALUES
                (0, 'SAP', 2, true, true, 'Sanal/dijital para birimi (sermaye olamaz)'),
                (1, 'USD', 2, true, true, NULL),
                (2, 'EUR', 2, true, true, NULL),
                (3, 'TRY', 2, true, true, NULL),
                (4, 'TMT', 2, true, true, 'Türkmenistan Manatı — gerçek sermaye para birimi')
            ON CONFLICT (currency_code) DO UPDATE
              SET wallet_columns_provisioned = true, is_active = true
        `);
    }

    async function seedRolePresets(client) {
        const registryRoot = process.env.REGISTRY_ROOT || '';
        const screenMapPath = process.env.PERMISSION_SCREEN_MAP_PATH
            || path.join(registryRoot, 'enums', 'permission_screen_map.json');

        const presets = loadRolePresets(screenMapPath, log);
        if (presets.length === 0) return;

        // permission_key label → smallint code
        const keyToCode = new Map();
        const enumMapsPath = process.env.ENUM_MAPS_PATH
            || path.join(registryRoot, 'enums', 'enum_maps.json');
        if (fs.existsSync(enumMapsPath)) {
            const em = JSON.parse(fs.readFileSync(enumMapsPath, 'utf8'));
            const workerPermEnum = em.enums?.worker_permission_key || {};
            for (const [codeStr, key] of Object.entries(workerPermEnum)) {
                keyToCode.set(key, Number(codeStr));
            }
        }
        // Fallback: 24_worker_permission_key.json doğrudan
        if (keyToCode.size === 0) {
            const directPath = path.join(path.dirname(enumMapsPath), 'enum_maps', '24_worker_permission_key.json');
            if (fs.existsSync(directPath)) {
                const wpe = JSON.parse(fs.readFileSync(directPath, 'utf8'));
                for (const [codeStr, key] of Object.entries(wpe.enums?.worker_permission_key || {})) {
                    keyToCode.set(key, Number(codeStr));
                }
            }
        }
        if (keyToCode.size === 0) {
            log.warn('worker_permission_key enum bulunamadı — role_presets seed atlanıyor');
            return;
        }

        // worker_permission_catalog'daki mevcut key'ler (doğrulama için)
        const { rows: catalogRows } = await client.query(
            `SELECT permission_key FROM nolbir_flutter.worker_permission_catalog WHERE is_active`
        );
        const catalogKeys = new Set(catalogRows.map(r => Number(r.permission_key)));

        let presetCount = 0, permCount = 0, skippedPerms = 0;
        for (const preset of presets) {
            const audienceCode = preset.audience === 'PLATFORM' ? 1 : 0;
            const { rows } = await client.query(
                `INSERT INTO nolbir_flutter.role_presets
                (preset_key, name, audience, default_position_type)
             VALUES ($1, $2, $3, $4)
             ON CONFLICT (preset_key) DO UPDATE
             SET name = EXCLUDED.name,
                 audience = EXCLUDED.audience,
                 default_position_type = EXCLUDED.default_position_type,
                 updated_at = CURRENT_TIMESTAMP
             RETURNING id`,
                [preset.key, preset.name, audienceCode, preset.default_position_type ?? null]
            );
            const presetId = rows[0].id;
            presetCount++;

            // Eski izinleri pasife al
            await client.query(
                `UPDATE nolbir_flutter.role_preset_permissions
                SET is_active = false
              WHERE preset_id = $1 AND is_active = true`,
                [presetId]
            );

            // Yeni izinleri ekle
            for (const permKeyLabel of (preset.permissions || [])) {
                const permCode = keyToCode.get(permKeyLabel);
                if (permCode === undefined) {
                    log.warn({ preset: preset.key, permKey: permKeyLabel },
                        'role_presets: bilinmeyen permission key, atlanıyor');
                    skippedPerms++;
                    continue;
                }
                if (!catalogKeys.has(permCode)) {
                    log.warn({ preset: preset.key, permKey: permKeyLabel, code: permCode },
                        'role_presets: worker_permission_catalog\'da yok, atlanıyor');
                    skippedPerms++;
                    continue;
                }
                await client.query(
                    `INSERT INTO nolbir_flutter.role_preset_permissions (preset_id, permission_key)
                 VALUES ($1, $2)
                 ON CONFLICT (preset_id, permission_key)
                 DO UPDATE SET is_active = true`,
                    [presetId, permCode]
                );
                permCount++;
            }
        }
        log.info({ presets: presetCount, permissions: permCount, skipped: skippedPerms },
            'role_presets seed tamam');
    }

    async function seedLicenseTypes(client) {
        await client.query(`
            INSERT INTO nolbir_flutter.license_types (license_type, is_exclusive)
            VALUES
                (0, true), (1, true), (2, true),
                (10,false),(11,false),(12,false),(13,false),(14,false),(15,false),(16,false),(17,false),
                (20,false),(21,false),(22,false),(23,false),(24,false),(25,false),(26,false),(27,false),(28,false),(29,false),
                (30,false),(31,false),(32,false),(33,false),(34,false),
                (40,false),(41,false),(42,false),(43,false),(44,false),(45,false),(46,false),(47,false),(48,false),
                (50,false),(51,false),(52,false),(53,false),(54,false),(55,false),(56,false),(57,false),(58,false),
                (60,false),(61,false),(62,false),(63,false),(64,false),(65,false),(66,false),
                (70,false),(71,false),(72,false),(73,false),
                (80,false),(81,false),(82,false),(83,false),(84,false),
                (90,false),(91,false),(92,false),(93,false),(94,false),(95,false),(96,false),
                (100,false),(101,false),(102,false),(103,false),(104,false),
                (110,false),(111,false),(112,false),(113,false),(114,false),
                (120,false),(121,false),(122,false),(123,false),
                (130,false),(131,false),
                (140,false),(141,false),(142,false),(143,false)
            ON CONFLICT (license_type) DO UPDATE
            SET is_exclusive = EXCLUDED.is_exclusive
            WHERE license_types.is_exclusive IS DISTINCT FROM EXCLUDED.is_exclusive
        `);
    }

    async function seedWorkerPermissionCatalog(client) {
        const catalog = loadPermissionCatalog(log);
        let inserted = 0;
        for (const p of catalog.values()) {
            const r = await client.query(
                `INSERT INTO nolbir_flutter.worker_permission_catalog
                    (permission_key, screen_key, description, required_license_type,
                     is_sensitive, is_default_for_employee, is_active)
                VALUES ($1, $2, $3, $4, $5, $6, true)
                ON CONFLICT (permission_key) DO UPDATE
                SET screen_key = EXCLUDED.screen_key,
                    description = EXCLUDED.description,
                    required_license_type = EXCLUDED.required_license_type,
                    is_sensitive = EXCLUDED.is_sensitive,
                    is_default_for_employee = EXCLUDED.is_default_for_employee,
                    is_active = true
                WHERE worker_permission_catalog.description IS DISTINCT FROM EXCLUDED.description
                    OR worker_permission_catalog.required_license_type IS DISTINCT FROM EXCLUDED.required_license_type
                    OR worker_permission_catalog.is_sensitive IS DISTINCT FROM EXCLUDED.is_sensitive
                    OR worker_permission_catalog.is_default_for_employee IS DISTINCT FROM EXCLUDED.is_default_for_employee`,
                [p.code, p.screen_key, p.description, p.license_code,
                p.is_sensitive, p.is_default_for_employee]
            );
            if (r.rowCount > 0) inserted++;
        }
        log.info({ inserted, total: catalog.size }, 'worker_permission_catalog seed');
    }

    async function seedGovernmentTaxAuthorities(client) {
        // Türkmenistan için varsayılan vergi dairesi (TMT kabul eden)
        await client.query(`
            INSERT INTO nolbir_flutter.government_tax_authorities
                (country_code, authority_name, tax_office_code, accepted_currency, is_active)
            VALUES (0, 'Türkmenistanyň Baş Salgyt Müdirligi', 'TM-MAIN', 4, true)
            ON CONFLICT DO NOTHING
        `);
        // Türkiye için (TRY)
        await client.query(`
            INSERT INTO nolbir_flutter.government_tax_authorities
                (country_code, authority_name, tax_office_code, accepted_currency, is_active)
            VALUES (1, 'Gelir İdaresi Başkanlığı', 'TR-GIB', 3, true)
            ON CONFLICT DO NOTHING
        `);
    }

    async function seedTaxRatesAndRules(client) {
        // Türkmenistan: KDV %15, Stopaj %10, Kurumlar %8
        const { rows: auth } = await client.query(
            `SELECT id FROM nolbir_flutter.government_tax_authorities
              WHERE country_code = 0 AND is_active LIMIT 1`
        );
        const authId = auth[0]?.id;
        if (!authId) return;
        await client.query(`
            INSERT INTO nolbir_flutter.tax_rates_and_rules
                (country_code, tax_authority_id, tax_type, category_code, tax_rate,
                 is_withholding, is_active, effective_from)
            VALUES
                (0, $1, 0, 0, 0.1500, false, true, CURRENT_DATE),  -- VAT_KDV %15
                (0, $1, 1, 0, 0.1000, true,  true, CURRENT_DATE),  -- WITHHOLDING %10
                (0, $1, 3, 0, 0.0800, false, true, CURRENT_DATE)   -- CORPORATE %8
            ON CONFLICT DO NOTHING
        `, [authId]);
    }

    async function seedVerificationRequirements(client) {
        // SQL'deki 22 satır (idempotent)
        await client.query(`
            INSERT INTO nolbir_flutter.verification_requirements
                (operation_type, country_code, required_level, effective_from, is_active)
            VALUES
                (0,  NULL, 0, CURRENT_DATE, true),
                (10, NULL, 1, CURRENT_DATE, true),
                (11, NULL, 1, CURRENT_DATE, true),
                (12, NULL, 1, CURRENT_DATE, true),
                (1,  NULL, 2, CURRENT_DATE, true),
                (2,  NULL, 2, CURRENT_DATE, true),
                (3,  NULL, 2, CURRENT_DATE, true),
                (7,  NULL, 2, CURRENT_DATE, true),
                (8,  NULL, 2, CURRENT_DATE, true),
                (9,  NULL, 2, CURRENT_DATE, true),
                (13, NULL, 2, CURRENT_DATE, true),
                (14, NULL, 2, CURRENT_DATE, true),
                (15, NULL, 2, CURRENT_DATE, true),
                (18, NULL, 2, CURRENT_DATE, true),
                (19, NULL, 2, CURRENT_DATE, true),
                (20, NULL, 2, CURRENT_DATE, true),
                (4,  NULL, 2, CURRENT_DATE, true),
                (5,  NULL, 2, CURRENT_DATE, true),
                (6,  NULL, 2, CURRENT_DATE, true),
                (16, NULL, 3, CURRENT_DATE, true),
                (17, NULL, 3, CURRENT_DATE, true),
                (21, NULL, 4, CURRENT_DATE, true)
            ON CONFLICT DO NOTHING
        `);
    }

    async function seedAnalyticsMetricTypes(client) {
        await client.query(`
            INSERT INTO nolbir_flutter.analytics_metric_types
                (metric_code, metric_key, display_name, description, source_tables, aggregation_period, is_public)
            VALUES
                (1, 'MONTHLY_ORDER_COUNT', 'Aýlyk sargyt sany', 'Aylık sipariş adedi', ARRAY['marketplace_orders','order_items'], 'MONTHLY', true),
                (2, 'MONTHLY_REVENUE_TOTAL', 'Aýlyk girdeji', 'Aylık brüt satış geliri', ARRAY['marketplace_orders','order_items'], 'MONTHLY', true),
                (3, 'AVG_RATING_SCORE', 'Ortaça baha', 'Değerlendirme ortalaması', ARRAY['ratings','institution_domain_reputations'], 'MONTHLY', true),
                (4, 'RATING_COUNT', 'Baha sany', 'Toplam değerlendirme adedi', ARRAY['ratings'], 'MONTHLY', true),
                (5, 'DISPUTE_RATE', 'Jedel derejesi', 'İtiraz / toplam sipariş oranı', ARRAY['transaction_disputes_and_refunds','marketplace_orders'], 'MONTHLY', true),
                (6, 'ON_TIME_DELIVERY_RATE', 'Wagtynda eltip bermek', 'SLA içinde teslim oranı', ARRAY['logistics_shipment_details','institution_sla_metrics'], 'MONTHLY', true),
                (7, 'EMPLOYEE_COUNT_BAND', 'Işgär sany zolagy', 'Çalışan sayısı (aralık)', ARRAY['worker_institution_positions'], 'MONTHLY', true),
                (8, 'COMPLIANCE_STATUS', 'Uýgunlyk ýagdaýy', 'Uyum kontrolü durumu', ARRAY['institutions','institution_compliance_checks'], 'MONTHLY', true),
                (9, 'EQUITY_FAIR_VALUE_ESTIMATE', 'Paýyň adalatly bahasy', 'Hisse başına adil değer', ARRAY['institutions','institution_shareholders'], 'QUARTERLY', true)
            ON CONFLICT (metric_code) DO NOTHING
        `);
    }

    async function seedSystemFeatureFlags(client) {
        await client.query(`
            INSERT INTO nolbir_flutter.system_feature_flags
                (feature_key, is_enabled, rules_json, description)
            VALUES
                (0,  true, '{}', 'WITHDRAWAL_ENABLED'),
                (1,  true, '{}', 'DEPOSIT_ENABLED'),
                (2,  true, '{}', 'TRANSFER_ENABLED'),
                (3,  true, '{}', 'B2B_EXCHANGE_ACTIVE'),
                (4,  true, '{}', 'CURRENCY_CONVERSION_ENABLED'),
                (5,  true, '{}', 'MARKETPLACE_ENABLED'),
                (6,  true, '{}', 'BETTING_ENABLED'),
                (7,  true, '{}', 'INSURANCE_ENABLED'),
                (8,  true, '{}', 'NEW_REGISTRATION_ENABLED'),
                (9,  true, '{}', 'INSTITUTION_FORMATION_ENABLED'),
                (10, true, '{}', 'PAYROLL_ENABLED'),
                (11, true, '{}', 'PROMOTIONS_ENABLED'),
                (12, true, '{}', 'AI_ANALYSIS_ENABLED'),
                (13, false,'{}', 'MAINTENANCE_MODE')
            ON CONFLICT (feature_key) DO NOTHING
        `);
    }

    async function seedDigitalContracts(client) {
        // Platform kullanım sözleşmesi (TR)
        await client.query(`
            INSERT INTO nolbir_flutter.digital_contracts
                (contract_type, country_code, title, digital_contract_version,
                 content_text, content_sha256, is_active, effective_date)
            VALUES
                (0, 0, 'Nolbir Platforma Ulanyş Şertnamasy (TMT)', '1.0.0',
                 'Bu sözleşme Nolbir platformasynyň ulanylyş şertlerini kesgitleýär...',
                 encode(sha256('platform-tm-1.0.0'::bytea), 'hex'), true, CURRENT_TIMESTAMP),
                (1, 0, 'Müşderi Şertleri (TMT)', '1.0.0',
                 'Müşderi şertleri...', encode(sha256('customer-tm-1.0.0'::bytea), 'hex'), true, CURRENT_TIMESTAMP),
                (3, 0, 'Iş Şertnamasy (TMT)', '1.0.0',
                 'Iş şertnamasy...', encode(sha256('employment-tm-1.0.0'::bytea), 'hex'), true, CURRENT_TIMESTAMP),
                (4, 0, 'Ortaçlyk Şertnamasy (TMT)', '1.0.0',
                 'Ortaçlyk şertnamasy...', encode(sha256('partnership-tm-1.0.0'::bytea), 'hex'), true, CURRENT_TIMESTAMP)
            ON CONFLICT DO NOTHING
        `);
    }

    async function seedJurisdictionRules(client) {
        await client.query(`
            INSERT INTO nolbir_flutter.jurisdiction_rule_types (rule_code, rule_domain, description, parameter_schema)
            VALUES
                (0, 0, 'EMPLOYMENT_NOTICE', '{"type":"object"}'),
                (1, 0, 'EMPLOYMENT_SEVERANCE', '{"type":"object"}'),
                (2, 0, 'LEAVE_PAYOUT', '{"type":"object"}'),
                (3, 1, 'PARTNER_EXIT_ENTITLEMENT', '{"type":"object"}'),
                (4, 2, 'DISPUTE_PROCESS', '{"type":"object"}')
            ON CONFLICT (rule_code) DO NOTHING
        `);
    }

    async function seedCommissionRules(client) {
        await client.query(`
            INSERT INTO nolbir_flutter.commission_rules
                (category_code, actor_type, commission_type, commission_value, currency, is_active)
            VALUES
                (NULL, 2, 0, 0.0200, NULL, true),   -- Kurum: %2
                (NULL, 0, 0, 0.0100, NULL, true)    -- Kullanıcı: %1
            ON CONFLICT DO NOTHING
        `);
        await client.query(`
            INSERT INTO nolbir_flutter.system_commissions
                (currency, user_type, tx_type, base_rate)
            VALUES
                (4, 0, 0, 0.0050),
                (4, 1, 0, 0.0050),
                (4, 2, 0, 0.0050)
            ON CONFLICT DO NOTHING
        `);
    }

    async function seedExchangeRateSources(client) {
        await client.query(`
            INSERT INTO nolbir_flutter.exchange_rate_sources
                (country_code, source_type, source_name, priority, max_rate_age_seconds, is_active)
            VALUES
                (0, 0, 'Türkmenistanyň Merkezi Banky', 0, 3600, true),
                (1, 0, 'TCMB', 0, 3600, true)
            ON CONFLICT DO NOTHING
        `);
    }

    async function seedInstitutionOperatingRules(client) {
        await client.query(`
            INSERT INTO nolbir_flutter.institution_operating_rules
                (category_code, rule_key, rule_value, is_mandatory, description, is_active)
            VALUES
                (NULL, 0, '{"license_type": 20}'::jsonb, true, 'Genel ticaret için lisans gerekli', true),
                (NULL, 1, '{"permit_type": 0}'::jsonb, true, 'Faaliyet izni gerekli', true)
            ON CONFLICT (category_code, rule_key) DO NOTHING
        `);
    }

    async function seedInstitutionPrivilegeTiers(client) {
        await client.query(`
            INSERT INTO nolbir_flutter.institution_privilege_tiers
                (category_code, tier_code, basis, min_threshold, min_rating_count, effect_json, description, is_active)
            VALUES
                (NULL, 0, 0, 4.50, 10, '{"featured_boost": true}'::jsonb, '4.5+ ortalama, 10+ değerlendirme → öne çıkan', true),
                (NULL, 1, 2, 90.00, 0, '{"priority_support": true}'::jsonb, '90+ uyum skoru → öncelikli destek', true)
            ON CONFLICT DO NOTHING
        `);
    }

    async function seedCategoryCountryRules(client) {
        // Varsayılan KAPALI: tüm ülkeler için varsayılan satır (yoksa yayın yapılamaz)
        await client.query(`
            INSERT INTO nolbir_flutter.category_country_rules
                (category_code, country_code, is_allowed, effective_from, notes)
            VALUES
                (0, NULL, false, CURRENT_DATE, 'Varsayılan: tüm kategoriler kapalı')
            ON CONFLICT DO NOTHING
        `);
    }

    async function seedLicensedTypes(client) {
        await client.query(`
            INSERT INTO nolbir_flutter.licensed_banks
                (country_code, bank_name, bank_license_number, bank_license_type, swift_code, is_active, notes)
            VALUES
                (0, 'Türkmenbaşy Döwlet Täjirçilik Banky', 'TM-BANK-001', 0, 'TUTBTM2X', true, 'Devlet ticari bank'),
                (0, 'Senagat Paýdarlar Täjirçilik Banky', 'TM-BANK-002', 0, 'SJTM', true, 'Devlet bank'),
                (0, 'Halkbank', 'TM-BANK-003', 0, 'HALKTMM', true, 'Halk bank'),
                (0, 'Türkmenistanyň Merkezi Banky', 'TM-CB-001', 3, NULL, true, 'Merkez bankası'),
                (1, 'Türkiye Cumhuriyeti Ziraat Bankası', 'TR-BANK-001', 0, 'TCZBTR2A', true, 'Kamu bankası'),
                (1, 'Türkiye İş Bankası', 'TR-BANK-002', 0, 'ISBKTRIS', true, 'Özel banka'),
                (1, 'Garanti BBVA', 'TR-BANK-003', 0, 'TGBATRIS', true, 'Özel banka'),
                (1, 'Türkiye Cumhuriyet Merkez Bankası', 'TR-CB-001', 3, 'TCMBTR2A', true, 'Merkez bankası')
            ON CONFLICT (country_code, bank_license_number) DO NOTHING
        `);
    }

    // ------------------------------------------------------------
    // FAZ 1: Kullanıcı + cüzdan + başlangıç bakiyesi
    // ------------------------------------------------------------
    async function getOrCreatePartnerUser(client, partner) {
        const email = String(partner.email).trim().toLowerCase();
        const { rows } = await client.query(
            `SELECT id, email, user_name, full_name FROM nolbir_flutter.users
              WHERE lower(email) = $1 LIMIT 1`, [email]
        );
        if (rows[0]) return { user: rows[0], created: false };

        const hash = await bcrypt.hash(partner.password, BCRYPT_ROUNDS);
        const { rows: ins } = await client.query(
            `INSERT INTO nolbir_flutter.users
                (email, password_hash, user_name, full_name, birth_date,
                 nationality_country_code, phone_no, is_active)
             VALUES ($1, $2, $3, $4, $5, $6, $7, true)
             RETURNING id, email, user_name, full_name`,
            [email, hash, partner.user_name || null, partner.full_name || null,
                partner.birth_date || null,
                partner.nationality_country_code == null ? null : Number(partner.nationality_country_code),
                partner.phone_no || null]
        );
        const user = ins[0];

        // A1 + A2 otomatik (genesis kurucusu güvenilir)
        await client.query(
            `INSERT INTO nolbir_flutter.user_verification_levels
                (user_id, verification_level, level_status, verified_at)
             VALUES ($1, 0, 0, CURRENT_TIMESTAMP),
                    ($1, 1, 0, CURRENT_TIMESTAMP)
             ON CONFLICT (user_id, verification_level) WHERE level_status = 0 DO NOTHING`,
            [user.id]
        );
        log.info({ userId: user.id, email, levels: ['A1', 'A2'] }, '🟢 Genesis kurucusu: A1+A2');
        return { user, created: true };
    }

    async function ensureUserWallet(client, userId, currencyCode, walletType = 0) {
        const { rows } = await client.query(
            `SELECT nolbir_flutter.fn_get_or_create_user_wallet($1, $2::smallint, $3::smallint) AS wallet_id`,
            [userId, walletType, currencyCode]
        );
        return rows[0].wallet_id;
    }

    async function seedInitialBalance(client, userId, walletId, amountTMT, email) {
        if (Number(amountTMT) <= 0) return null;

        // Idempotency: bu cüzdana genesis başlangıç bakiyesi zaten yüklendi mi?
        const { rows: existing } = await client.query(
            `SELECT 1 FROM nolbir_flutter.transactions
              WHERE receiver_wallet_id = $1
                AND transaction_metadata->>'genesis' = 'initial_balance'
                AND transaction_metadata->>'partner_email' = $2
              LIMIT 1`,
            [walletId, email]
        );
        if (existing[0]) return null;

        // fn_wallet_post_transfer ile gerçek transfer
        const { rows: tx } = await client.query(
            `SELECT * FROM nolbir_flutter.fn_wallet_post_transfer(
                NULL::uuid, $1::uuid, $2::integer, $3::numeric, $4::smallint, 1::smallint,
                jsonb_build_object('genesis', 'initial_balance', 'partner_email', $5::text)
            )`,
            [walletId, userId, amountTMT, CAPITAL_CURRENCY, email]
        );
        return tx[0]?.o_transaction_id;
    }

    // ------------------------------------------------------------
    // FAZ 2: Kurum + merkez şube + cüzdanlar + lisanslar + banka + hesap planı + vergi hesabı
    // ------------------------------------------------------------
    async function getOrCreateInstitution(client, companyCfg, defaults) {
        const taxNumber = companyCfg.tax_number;
        const countryCode = Number(companyCfg.country_code ?? defaults.country_code);

        const { rows } = await client.query(
            `SELECT id FROM nolbir_flutter.institutions
              WHERE tax_number = $1 AND country_code = $2 LIMIT 1`,
            [taxNumber, countryCode]
        );
        if (rows[0]) return { institutionId: rows[0].id, created: false };

        const { rows: ins } = await client.query(
            `INSERT INTO nolbir_flutter.institutions
                (institution_name, tax_number, tax_office, legal_form, country_code,
                 registration_number, board_approval_threshold, currency,
                 is_verified, is_active, compliance_status)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, true, true, 0)
             RETURNING id`,
            [
                companyCfg.name, taxNumber,
                companyCfg.tax_office || null,
                Number(companyCfg.legal_form ?? defaults.legal_form),
                countryCode,
                companyCfg.registration_number || null,
                Number(companyCfg.board_approval_threshold ?? defaults.board_approval_threshold),
                Number(companyCfg.currency_code ?? defaults.currency_code),
            ]
        );
        return { institutionId: ins[0].id, created: true };
    }

    async function ensureHeadquartersBranch(client, institutionId, companyCfg, defaults) {
        const { rows: existing } = await client.query(
            `SELECT id FROM nolbir_flutter.institution_branches
              WHERE institution_id = $1 AND is_headquarters = true LIMIT 1`,
            [institutionId]
        );
        if (existing[0]) return existing[0].id;

        const { rows } = await client.query(
            `INSERT INTO nolbir_flutter.institution_branches
                (institution_id, branch_code, branch_name, country_code,
                 is_headquarters, institution_branch_address, verified_at, is_active)
             VALUES ($1, 'HQ', $2, $3, true, $4, CURRENT_TIMESTAMP, true)
             RETURNING id`,
            [
                institutionId,
                LEFT_SAFE(`${companyCfg.name} - Merkez`, 150),
                Number(companyCfg.country_code ?? defaults.country_code),
                companyCfg.office_address || null,
            ]
        );
        return rows[0].id;
    }

    async function ensureInstitutionWallet(client, institutionId, currencyCode) {
        const { rows } = await client.query(
            `SELECT id FROM nolbir_flutter.wallets
              WHERE institution_id = $1 AND currency = $2 AND wallet_status <> 2 LIMIT 1`,
            [institutionId, currencyCode]
        );
        if (rows[0]) return rows[0].id;
        const { rows: ins } = await client.query(
            `INSERT INTO nolbir_flutter.wallets (wallet_type, institution_id, wallet_number, currency)
             VALUES (1, $1, 'INS-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 18)), $2)
             RETURNING id`,
            [institutionId, currencyCode]
        );
        return ins[0].id;
    }

    async function ensureInstitutionLicenses(client, institutionId, licenseCodes, grantedBy) {
        let n = 0;
        for (const code of licenseCodes) {
            const { rows: lt } = await client.query(
                `SELECT is_exclusive FROM nolbir_flutter.license_types WHERE license_type = $1`,
                [code]
            );
            if (!lt[0]) {
                throw Object.assign(
                    new Error(`license_types'ta kod yok: ${code}`),
                    { statusCode: 500, code: 'LICENSE_TYPE_MISSING', details: { code } });
            }
            const isExclusive = lt[0].is_exclusive;

            // Idempotency: (institution_id, license_type) kontrolü
            const { rows: existing } = await client.query(
                `SELECT id FROM nolbir_flutter.institution_licenses
                  WHERE institution_id = $1 AND license_type = $2
                    AND license_status IN (0, 1) LIMIT 1`,
                [institutionId, code]
            );
            if (existing[0]) continue;

            const r = await client.query(
                `INSERT INTO nolbir_flutter.institution_licenses
                    (institution_id, license_type, is_exclusive, country_code,
                     license_status, valid_from, granted_by_user_id, notes)
                 VALUES ($1, $2, $3, NULL, 0, CURRENT_DATE, $4, 'Genesis bootstrap')`,
                [institutionId, code, isExclusive, grantedBy]
            );
            if (r.rowCount > 0) n++;
        }
        return n;
    }

    async function ensureBankAccount(client, institutionId, bankCfg, accountCfg, founderUserId, institutionName) {
        const { rows: pbRows } = await client.query(
            `SELECT id FROM nolbir_flutter.partner_banks
              WHERE country_code = $1 AND bank_license_number = $2 LIMIT 1`,
            [bankCfg.country_code, bankCfg.license_number]
        );
        let partnerBankId = pbRows[0]?.id;
        if (!partnerBankId) {
            const { rows: ins } = await client.query(
                `INSERT INTO nolbir_flutter.partner_banks
                    (contracting_institution_id, bank_name, country_code, bank_license_number,
                     partner_bank_status, valid_from, created_by_user_id)
                 VALUES ($1, $2, $3, $4, 0, CURRENT_DATE, $5)
                 RETURNING id`,
                [institutionId, bankCfg.name, bankCfg.country_code, bankCfg.license_number, founderUserId]
            );
            partnerBankId = ins[0].id;
        }

        // Idempotency: IBAN sabit (Date.now() yok)
        const iban = `TM-TEST-${institutionId}-${accountCfg.currency_code}`;
        const { rows: existing } = await client.query(
            `SELECT id FROM nolbir_flutter.real_world_accounts
              WHERE owner_institution_id = $1 AND account_code = $2 LIMIT 1`,
            [institutionId, `RWA-${institutionId}-${accountCfg.currency_code}`]
        );
        if (existing[0]) {
            return { partner_bank_id: partnerBankId, real_world_account_id: existing[0].id };
        }

        const { rows: rwaRows } = await client.query(
            `INSERT INTO nolbir_flutter.real_world_accounts
                (owner_institution_id, partner_bank_id, account_code, account_name,
                 account_type, account_role, country_code, bank_name,
                 iban_or_account_no, account_holder_name, currency,
                 current_balance, verification_status, verified_by_user_id, verified_at, is_active)
             VALUES ($1, $2, $3, $4, 0, $5, $6, $7, $8, $9, $10, $11, 1, $12, CURRENT_TIMESTAMP, true)
             RETURNING id`,
            [
                institutionId, partnerBankId,
                `RWA-${institutionId}-${accountCfg.currency_code}`,
                `Genesis hesaby (${accountCfg.currency_code})`,
                Number(accountCfg.account_role ?? 2),
                bankCfg.country_code, bankCfg.name,
                iban, institutionName,
                Number(accountCfg.currency_code),
                accountCfg.initial_balance || '0.00000000',
                founderUserId,
            ]
        );
        return { partner_bank_id: partnerBankId, real_world_account_id: rwaRows[0].id };
    }

    async function ensureChartOfAccounts(client, institutionId, currencyCode) {
        let n = 0;
        for (const [code, name, category] of STANDARD_CHART_OF_ACCOUNTS) {
            const r = await client.query(
                `INSERT INTO nolbir_flutter.chart_of_accounts
                    (institution_id, account_code, account_name, account_category, currency, is_active)
                 VALUES ($1, $2, $3, $4, $5, true)
                 ON CONFLICT (institution_id, account_code) DO NOTHING`,
                [institutionId, code, name, category, currencyCode]
            );
            if (r.rowCount > 0) n++;
        }
        return n;
    }

    async function linkBankAccountToChart(client, institutionId, realWorldAccountId, currencyCode) {
        // 1010 (Banka) hesabını banka hesabına bağla
        await client.query(
            `UPDATE nolbir_flutter.chart_of_accounts
                SET real_world_account_id = $1, updated_at = CURRENT_TIMESTAMP
              WHERE institution_id = $2 AND account_code = '1010' AND currency = $3
                AND real_world_account_id IS NULL`,
            [realWorldAccountId, institutionId, currencyCode]
        );
    }

    async function ensureInstitutionTaxAccount(client, institutionId, currencyCode, founderUserId) {
        // Vergi dairesi (ülke bazlı)
        const { rows: inst } = await client.query(
            `SELECT country_code FROM nolbir_flutter.institutions WHERE id = $1`,
            [institutionId]
        );
        const countryCode = inst[0]?.country_code;
        const { rows: auth } = await client.query(
            `SELECT id FROM nolbir_flutter.government_tax_authorities
              WHERE country_code = $1 AND is_active AND accepted_currency = $2 LIMIT 1`,
            [countryCode, currencyCode]
        );
        if (!auth[0]) return null;

        // GL hesabı: 2010 (Vergi Borcu)
        const { rows: chart } = await client.query(
            `SELECT id FROM nolbir_flutter.chart_of_accounts
              WHERE institution_id = $1 AND account_code = '2010' AND currency = $2 LIMIT 1`,
            [institutionId, currencyCode]
        );
        if (!chart[0]) return null;

        // fn_provision_tax_account çağır
        const { rows: acct } = await client.query(
            `SELECT nolbir_flutter.fn_provision_tax_account(
                $1::integer, $2::integer, $3::smallint, $4::integer
            ) AS account_id`,
            [institutionId, auth[0].id, currencyCode, chart[0].id]
        );
        return acct[0]?.account_id;
    }

    // ------------------------------------------------------------
    // FAZ 3: Ortaklık + gerçek transfer + hisse
    // ------------------------------------------------------------
    async function ensurePartnerContribution(client, institutionId, partnerUser, userWalletId, institutionWalletId, contributionAmount, institutionName) {
        // Idempotency: bu katkı zaten yapıldı mı?
        const { rows: existing } = await client.query(
            `SELECT id FROM nolbir_flutter.institution_capital_contributions
              WHERE institution_id = $1 AND contributor_user_id = $2
                AND approval_id IS NULL AND cash_amount = $3
              LIMIT 1`,
            [institutionId, partnerUser.id, contributionAmount]
        );
        if (existing[0]) return { contributionId: existing[0].id, transactionId: null };

        // GERÇEK TRANSFER: kullanıcı cüzdanı → kurum cüzdanı
        const { rows: tx } = await client.query(
            `SELECT * FROM nolbir_flutter.fn_wallet_post_transfer(
                $1::uuid, $2::uuid, $3::integer, $4::numeric, $5::smallint, 20::smallint,
                jsonb_build_object('genesis', 'capital_contribution',
                           'institution_id', $6::int,
                           'institution_name', $7::text)
            )`,
            [userWalletId, institutionWalletId, partnerUser.id, contributionAmount, CAPITAL_CURRENCY, institutionId, institutionName]
        );
        const txId = tx[0]?.o_transaction_id;
        const txAt = tx[0]?.o_created_at;

        // Katkı kaydı
        const { rows: cc } = await client.query(
            `INSERT INTO nolbir_flutter.institution_capital_contributions
                (institution_id, contributor_user_id, contribution_type, cash_amount,
                 cash_currency, contribution_value, valuation_currency,
                 institution_capital_contribution_status, resolution_notes)
             VALUES ($1, $2, 0, $3, $4, $3, $4, 1, 'Genesis kuruluş sermayesi')
             RETURNING id`,
            [institutionId, partnerUser.id, contributionAmount, CAPITAL_CURRENCY]
        );
        return { contributionId: cc[0].id, transactionId: txId, transactionAt: txAt };
    }

    async function getPartnerWalletBalance(client, walletId) {
        const { rows } = await client.query(
            `SELECT balance FROM nolbir_flutter.wallets WHERE id = $1`,
            [walletId]
        );
        return Number(rows[0]?.balance || 0);
    }

    // ------------------------------------------------------------
    // FAZ 4: Yevmiye + fixed asset + reputation
    // ------------------------------------------------------------
    async function ensureCapitalJournal(client, institutionId, totalAmount, currencyCode, contributions) {
        const { rows: existing } = await client.query(
            `SELECT id FROM nolbir_flutter.journal_entries
              WHERE institution_id = $1
                AND journal_entry_description = 'Genesis açılış sermayesi'
              LIMIT 1`,
            [institutionId]
        );
        if (existing[0]) return existing[0].id;

        const { rows: acc } = await client.query(
            `SELECT id, account_code FROM nolbir_flutter.chart_of_accounts
              WHERE institution_id = $1 AND account_code IN ('1010','3000') AND currency = $2`,
            [institutionId, currencyCode]
        );
        const bankAcc = acc.find(a => a.account_code === '1010');
        const capAcc = acc.find(a => a.account_code === '3000');
        if (!bankAcc || !capAcc) {
            throw new Error(`Hesap planı eksik: institution_id=${institutionId}`);
        }

        // reference_type: 20 = CAPITAL_CONTRIBUTION (transaction_type ile aynı)
        const { rows: je } = await client.query(
            `INSERT INTO nolbir_flutter.journal_entries
                (institution_id, entry_number, journal_entry_description,
                 reference_type, reference_id, journal_entry_status)
             VALUES ($1, $2, 'Genesis açılış sermayesi', 20, $3, 1)
             RETURNING id`,
            [institutionId, `JE-GENESIS-${institutionId}`, contributions[0]?.contributionId]
        );
        const jeId = je[0].id;

        await client.query(
            `INSERT INTO nolbir_flutter.journal_entry_lines
                (institution_id, journal_entry_id, account_id, debit_amount, credit_amount, currency, line_description)
             VALUES ($1, $2, $3, $4, 0, $5, 'Banka hesabına sermaye girişi')`,
            [institutionId, jeId, bankAcc.id, totalAmount, currencyCode]
        );
        await client.query(
            `INSERT INTO nolbir_flutter.journal_entry_lines
                (institution_id, journal_entry_id, account_id, debit_amount, credit_amount, currency, line_description)
             VALUES ($1, $2, $3, 0, $4, $5, 'Ödenmiş sermaye')`,
            [institutionId, jeId, capAcc.id, totalAmount, currencyCode]
        );
        return jeId;
    }

    async function ensureFixedAsset(client, institutionId, partnerUserId, assetCfg, currencyCode) {
        // Idempotency: (owner_institution_id, asset_name)
        const { rows: existing } = await client.query(
            `SELECT id FROM nolbir_flutter.fixed_assets
              WHERE owner_institution_id = $1 AND asset_name = $2 AND is_active = true
              LIMIT 1`,
            [institutionId, assetCfg.asset_name]
        );
        if (existing[0]) return existing[0].id;

        const { rows } = await client.query(
            `INSERT INTO nolbir_flutter.fixed_assets
                (owner_institution_id, owner_user_id, asset_type, asset_name, description,
                 acquisition_value, acquisition_currency, acquisition_date,
                 current_book_value, fixed_asset_status, is_active, registered_by_user_id)
             VALUES ($1, NULL, $2, $3, $4, $5, $6, $7, $5, 0, true, $8)
             RETURNING id`,
            [
                institutionId,
                Number(assetCfg.asset_type ?? 0),
                assetCfg.asset_name,
                assetCfg.description || null,
                assetCfg.acquisition_value,
                Number(assetCfg.currency_code ?? currencyCode),
                assetCfg.acquisition_date,
                partnerUserId,
            ]
        );
        return rows[0].id;
    }

    async function ensureFixedAssetDocument(client, assetId, assetCfg, partnerUserId, institutionId) {
        // Config'te document_type varsa, bir belge kaydı oluştur (media dosyası yoksa placeholder)
        // Not: gerçek dosya uploadDocs ile yüklenir; burada sadece belge kaydı açılır
        if (!assetCfg.document_type) return null;

        // Idempotency
        const { rows: existing } = await client.query(
            `SELECT id FROM nolbir_flutter.fixed_asset_documents
              WHERE fixed_asset_id = $1 AND document_type = $2 LIMIT 1`,
            [assetId, Number(assetCfg.document_type)]
        );
        if (existing[0]) return existing[0].id;

        // Not: media_asset_id zorunlu değil (NULL olabilir); gerçek dosya uploadDocs ile bağlanır
        // Burada sadece "belge bekleniyor" kaydı açıyoruz
        return null;  // media olmadan kayıt açmıyoruz; uploadDocs ile yüklenecek
    }

    async function ensureFixedAssetValuation(client, assetId, assetCfg, partnerUserId) {
        // Idempotency: (fixed_asset_id, valuation_date)
        const { rows: existing } = await client.query(
            `SELECT id FROM nolbir_flutter.fixed_asset_valuations
              WHERE fixed_asset_id = $1 AND valuation_date = $2 LIMIT 1`,
            [assetId, assetCfg.acquisition_date]
        );
        if (existing[0]) return existing[0].id;

        // appraisal_document_id zorunlu (FK); şimdilik placeholder belge açalım
        // Not: gerçek belge uploadDocs ile yüklenir; burada valuation kaydı için
        // geçici bir belge kaydı açıyoruz (media_asset_id NULL olabilir mi? Hayır, zorunlu)
        // Bu yüzden valuation kaydını uploadDocs sonrası açacağız; şimdilik atla
        return null;
    }

    async function ensureInstitutionReputationStart(client, institutionId) {
        // Kategorisiz (category_code = 0 = tüm kategoriler) başlangıç itibarı
        await client.query(
            `INSERT INTO nolbir_flutter.institution_domain_reputations
                (institution_id, category_code, total_rating_count, average_score, compliance_score, updated_at)
             VALUES ($1, 0, 0, 5.00, 100.00, CURRENT_TIMESTAMP)
             ON CONFLICT (institution_id, category_code) DO NOTHING`,
            [institutionId]
        );
    }

    // ------------------------------------------------------------
    // FAZ 6: Finalizasyon + audit
    // ------------------------------------------------------------
    async function writeGenesisAudit(client, { ipAddress, certFingerprint, action, targetUserId, success, errorDetail, modules }) {
        await client.query(
            `INSERT INTO nolbir_flutter.genesis_audit_log
                (invoked_by_ip, cert_fingerprint, action, target_user_id,
                 modules_added, success, error_detail)
             VALUES ($1, $2, $3, $4, $5, $6, $7)`,
            [ipAddress || '0.0.0.0', certFingerprint || null, action || 0, targetUserId || null,
            modules || [], success !== false, errorDetail || null]
        );
    }

    // ============================================================
    // ANA ORKESTRATÖR
    // ============================================================
    async function runAll({ ipAddress, certFingerprint, deviceInfo } = {}) {
        const cfg = loadGenesisConfig(log);
        const client = await pg().connect();
        const summary = { companies: [], errors: [], partners: {} };
        try {
            await client.query('BEGIN');

            // system_setup_state kilidi
            await client.query(
                `SELECT id FROM nolbir_flutter.system_setup_state WHERE id = 1 FOR UPDATE`
            );

            // ========== FAZ 0: Referans seed ==========
            log.info('🟢 FAZ 0: Referans veri seed');
            await seedSupportedCurrencies(client);
            await seedLicenseTypes(client);
            await seedWorkerPermissionCatalog(client);
            await seedRolePresets(client);
            await seedGovernmentTaxAuthorities(client);
            await seedTaxRatesAndRules(client);
            await seedVerificationRequirements(client);
            await seedAnalyticsMetricTypes(client);
            await seedSystemFeatureFlags(client);
            await seedDigitalContracts(client);
            await seedJurisdictionRules(client);
            await seedCommissionRules(client);
            await seedExchangeRateSources(client);
            await seedInstitutionOperatingRules(client);
            await seedInstitutionPrivilegeTiers(client);
            await seedCategoryCountryRules(client);
            await seedLicensedTypes(client);

            // ========== FAZ 1: Kullanıcılar + cüzdanlar + başlangıç bakiyesi ==========
            log.info('🟢 FAZ 1: Kullanıcı cüzdanları + başlangıç bakiyesi');
            const partnerUsers = {};
            for (const [email, partnerCfg] of Object.entries(cfg.partners)) {
                const { user, created } = await getOrCreatePartnerUser(client, { ...partnerCfg, email });
                partnerUsers[email] = user;

                // TMT cüzdanı (sermaye için)
                const tmtWallet = await ensureUserWallet(client, user.id, CAPITAL_CURRENCY, 0);

                // Başlangıç bakiyesi (TMT)
                const txId = await seedInitialBalance(
                    client, user.id, tmtWallet,
                    partnerCfg.initial_balance.TMT, email
                );

                summary.partners[email] = {
                    user_id: user.id,
                    user_created: created,
                    tmt_wallet_id: tmtWallet,
                    initial_balance_tx: txId,
                    tmt_balance: await getPartnerWalletBalance(client, tmtWallet),
                };
            }

            // ========== FAZ 2-4: Her şirket ==========
            for (const companyCfg of cfg.companies) {
                log.info({ role: companyCfg.role }, '🟢 Şirket kurulumu');
                const result = await setupOneCompany(client, companyCfg, cfg, partnerUsers, ipAddress);
                summary.companies.push(result);
            }

            // ========== FAZ 6: Finalizasyon ==========
            const platformCompany = summary.companies.find(c => c.role === 'PLATFORM_OPERATOR');
            await client.query(
                `UPDATE nolbir_flutter.system_setup_state
                    SET genesis_completed = true,
                        genesis_completed_at = CURRENT_TIMESTAMP,
                        financial_completed = true,
                        financial_completed_at = CURRENT_TIMESTAMP,
                        founder_user_id = $1,
                        platform_institution_id = $2,
                        genesis_meta = $3::jsonb
                  WHERE id = 1`,
                [
                    platformCompany?.partners?.[0]?.user_id || null,
                    platformCompany?.institution_id || null,
                    JSON.stringify({ run_at: new Date().toISOString(), companies: summary.companies }),
                ]
            );

            // Genesis audit
            await writeGenesisAudit(client, {
                ipAddress, certFingerprint,
                action: 0, targetUserId: platformCompany?.partners?.[0]?.user_id,
                success: true, modules: [0, 1, 2],
            });

            await client.query('COMMIT');
            return summary;
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            try {
                await writeGenesisAudit(client, {
                    ipAddress, certFingerprint,
                    action: 0, success: false, errorDetail: err.message,
                });
            } catch (_) { }
            throw err;
        } finally {
            client.release();
        }
    }

    async function setupOneCompany(client, companyCfg, cfg, partnerUsers, ipAddress) {
        const defaults = cfg.defaults || {};
        const bank = cfg.bank;

        // 1) Kurum
        const { institutionId, created } = await getOrCreateInstitution(client, companyCfg, defaults);

        // 2) Merkez şube
        const hqBranchId = await ensureHeadquartersBranch(client, institutionId, companyCfg, defaults);

        // 3) Kurum cüzdanları (TMT öncelikli)
        const institutionWallets = {};
        const allCurrencies = new Set([
            CAPITAL_CURRENCY,  // ana para birimi her zaman
            ...(companyCfg.wallets?.institution_currencies || []),
        ]);
        for (const cur of allCurrencies) {
            institutionWallets[cur] = await ensureInstitutionWallet(client, institutionId, cur);
        }
        /*for (const cur of (companyCfg.wallets?.institution_currencies || [CAPITAL_CURRENCY])) {
            institutionWallets[cur] = await ensureInstitutionWallet(client, institutionId, cur);
        }
        // Sermaye için TMT cüzdanı zorunlu
        if (!institutionWallets[CAPITAL_CURRENCY]) {
            institutionWallets[CAPITAL_CURRENCY] = await ensureInstitutionWallet(client, institutionId, CAPITAL_CURRENCY);
        }*/

        // 4) Lisanslar (yetkilerden önce)
        const firstPartnerUser = partnerUsers[companyCfg.partners[0].email];
        const licensesAdded = await ensureInstitutionLicenses(
            client, institutionId, companyCfg.licenses || [], firstPartnerUser.id
        );

        // 5) Banka hesapları
        const bankAccounts = [];
        for (const accCfg of (companyCfg.bank_accounts || [])) {
            const b = await ensureBankAccount(
                client, institutionId, bank, accCfg, firstPartnerUser.id, companyCfg.name
            );
            bankAccounts.push({ ...b, currency: Number(accCfg.currency_code) });
        }

        // 5.5) Partner banks (companyCfg.partner_banks)
        const appPartnerBanks = Array.isArray(companyCfg.partner_banks) ? companyCfg.partner_banks : [];
        for (const pb of appPartnerBanks) {
            // licensed_bank_code → id çöz
            const { rows: lb } = await client.query(
                `SELECT * FROM nolbir_flutter.licensed_banks
         WHERE country_code = $1::smallint AND bank_license_number = $2::text AND is_active
         LIMIT 1`,
                [Number(companyCfg.country_code ?? defaults.country_code), pb.licensed_bank_code]
            );
            if (!lb[0]) {
                throw Object.assign(
                    new Error(`${companyCfg.role}: lisanslı banka bulunamadı: ${pb.licensed_bank_code}`),
                    { statusCode: 400, code: 'LICENSED_BANK_NOT_FOUND' });
            }
            const lbRow = lb[0];

            // Aynı banka zaten var mı?
            const { rows: existing } = await client.query(
                `SELECT id FROM nolbir_flutter.partner_banks
                WHERE country_code = $1::smallint AND bank_license_number = $2::text LIMIT 1`,
                [lbRow.country_code, lbRow.bank_license_number]
            );
            if (!existing[0]) {
                await client.query(
                    `INSERT INTO nolbir_flutter.partner_banks
                        (contracting_institution_id, bank_name, country_code,
                        bank_license_number, bank_license_type,
                        licensed_bank_id, agreement_media_id,
                        partner_bank_status, valid_from, valid_until, created_by_user_id)
                    VALUES ($1::int, $2::text, $3::smallint,
                        $4::text, $5::smallint,
                        $6::int, NULL::uuid,
                        0::smallint, COALESCE($7::date, CURRENT_DATE), $8::date, $9::int)`,
                    [
                        institutionId, lbRow.bank_name, lbRow.country_code,
                        lbRow.bank_license_number, lbRow.bank_license_type,
                        lbRow.id,
                        pb.valid_from || null, pb.valid_until || null,
                        firstPartnerUser.id,
                    ]
                );
            }
        }

        // 6) Hesap planı
        const currencyCode = Number(companyCfg.currency_code ?? CAPITAL_CURRENCY);
        const coaCount = await ensureChartOfAccounts(client, institutionId, currencyCode);

        // 7) 1010 hesabını banka hesabına bağla
        if (bankAccounts[0]) {
            await linkBankAccountToChart(client, institutionId, bankAccounts[0].real_world_account_id, bankAccounts[0].currency);
        }

        // 8) Vergi hesabı
        const taxAccountId = await ensureInstitutionTaxAccount(
            client, institutionId, CAPITAL_CURRENCY, firstPartnerUser.id
        );

        // 9) ORTAKLIK + GERÇEK TRANSFER + HİSSE
        const partnerResults = [];
        const contributions = [];
        let totalCapital = 0;

        for (const partnerCfg of companyCfg.partners) {
            const user = partnerUsers[partnerCfg.email];
            const tmtWallet = await ensureUserWallet(client, user.id, CAPITAL_CURRENCY, 0);
            const balance = await getPartnerWalletBalance(client, tmtWallet);

            // Katkı = bakiye × contribution_percentage
            const contributionAmount = round8(balance * Number(partnerCfg.contribution_percentage));
            if (contributionAmount <= 0) {
                throw Object.assign(
                    new Error(`${companyCfg.role} / ${partnerCfg.email}: katkı 0 (bakiye: ${balance}, oran: ${partnerCfg.contribution_percentage})`),
                    { statusCode: 400, code: 'ZERO_CONTRIBUTION' });
            }

            // GERÇEK TRANSFER + katkı kaydı
            const { contributionId, transactionId, transactionAt } = await ensurePartnerContribution(
                client, institutionId, user, tmtWallet, institutionWallets[CAPITAL_CURRENCY],
                contributionAmount, companyCfg.name
            );

            contributions.push({ partnerCfg, user, contributionId, contributionAmount, transactionId });
            totalCapital = round8(totalCapital + contributionAmount);
        }

        // 10) fn_bootstrap_institution_founder_v2 — hisse + pozisyon + yetki
        // share_percentage otomatik: katkı / toplam
        const partnersPayload = [];
        let assignedShare = 0;
        for (let i = 0; i < contributions.length; i++) {
            const c = contributions[i];
            let share;
            if (i === contributions.length - 1) {
                share = round8(1.0 - assignedShare);
            } else {
                share = round8(c.contributionAmount / totalCapital);
                assignedShare = round8(assignedShare + share);
            }
            partnersPayload.push({
                user_id: c.user.id,
                share_percentage: share,
                position_type: Number(c.partnerCfg.position_type ?? 2),
                board_member: c.partnerCfg.board_member !== false,
            });
        }
        await client.query(
            `SELECT nolbir_flutter.fn_bootstrap_institution_founder_v2($1, $2::jsonb)`,
            [institutionId, JSON.stringify(partnersPayload)]
        );

        // 11) Açılış yevmiyesi (toplam katkı)
        const journalEntryId = await ensureCapitalJournal(
            client, institutionId, totalCapital, CAPITAL_CURRENCY, contributions
        );

        // 12) Fixed assets
        const assetResults = [];
        for (const c of contributions) {
            for (const assetCfg of (c.partnerCfg.fixed_assets || [])) {
                const assetId = await ensureFixedAsset(
                    client, institutionId, c.user.id, assetCfg, CAPITAL_CURRENCY
                );
                if (assetId) {
                    assetResults.push({ asset_id: assetId, asset_name: assetCfg.asset_name });
                }
            }
        }

        // 13) Reputation başlangıç
        await ensureInstitutionReputationStart(client, institutionId);

        // 14) system_setup_state.secondary_institutions
        if (companyCfg.role !== 'PLATFORM_OPERATOR') {
            await client.query(
                `UPDATE nolbir_flutter.system_setup_state
                    SET secondary_institutions = COALESCE(secondary_institutions, '[]'::jsonb)
                        || jsonb_build_array(jsonb_build_object(
                              'role', $1::text,
                              'institution_id', $2::int,
                              'name', $3::text,
                              'created_at', $4::text))
                  WHERE id = 1`,
                [companyCfg.role, institutionId, companyCfg.name, new Date().toISOString()]
            );
        }

        return {
            role: companyCfg.role,
            name: companyCfg.name,
            institution_id: institutionId,
            created,
            hq_branch_id: hqBranchId,
            institution_wallets: institutionWallets,
            licenses_added: licensesAdded,
            bank_accounts: bankAccounts,
            chart_of_accounts_added: coaCount,
            tax_account_id: taxAccountId,
            total_capital: totalCapital,
            partners: contributions.map(c => ({
                user_id: c.user.id,
                email: c.user.email,
                contribution_amount: c.contributionAmount,
                share_percentage: round8(c.contributionAmount / totalCapital),
                contribution_id: c.contributionId,
                transaction_id: c.transactionId,
            })),
            fixed_assets: assetResults,
            journal_entry_id: journalEntryId,
        };
    }

    // ============================================================
    // uploadCompanyDocs / uploadPartnerDocs (mevcut kod + düzeltmeler)
    // ============================================================
    async function uploadCompanyDocs({ companyId, files, fields, uploadedByUserId }) {
        const client = await pg().connect();
        const uploaded = [];
        try {
            await client.query('BEGIN');

            const { rows: inst } = await client.query(
                `SELECT id, institution_name FROM nolbir_flutter.institutions WHERE id = $1 FOR UPDATE`,
                [companyId]
            );
            if (!inst[0]) {
                throw Object.assign(new Error(`Kurum bulunamadı: ${companyId}`), { statusCode: 404 });
            }
            const institutionId = inst[0].id;

            // Kurucu ortak
            const { rows: founder } = await client.query(
                `SELECT user_id FROM nolbir_flutter.institution_shareholders
                  WHERE institution_id = $1 AND is_active
                  ORDER BY share_percentage DESC, id LIMIT 1`,
                [institutionId]
            );
            if (!founder[0]) {
                throw Object.assign(new Error('Kurumun aktif ortağı yok.'), { statusCode: 409, code: 'NO_FOUNDER' });
            }
            const ownerUserId = founder[0].user_id;

            const results = {};

            // Vergi levhası (TRADE_REGISTRY = permit_type 3)
            if (files.company_tax_cert) {
                const up = await uploadOne(client, files.company_tax_cert, {
                    ownerUserId, mediaCategory: 2, mimeTypeCode: 4,
                });
                uploaded.push(up);
                const { rows: perm } = await client.query(
                    `INSERT INTO nolbir_flutter.institution_business_permits
                        (institution_id, country_code, permit_type, permit_number,
                         issuing_authority_name, media_asset_id, valid_from, verification_status,
                         reviewed_by_user_id, reviewed_at)
                     VALUES ($1, 0, 3, $2, $3, $4, CURRENT_DATE, 1, $5, CURRENT_TIMESTAMP)
                     RETURNING id`,
                    [institutionId, fields.company_tax_cert_number || null,
                        'Vergi Dairesi (Genesis)', up.media_asset_id, uploadedByUserId]
                );
                results.company_tax_cert = { media_asset_id: up.media_asset_id, permit_id: perm[0].id };
            }

            // Faaliyet izni (BUSINESS_OPERATION = permit_type 0)
            if (files.company_activity_permit) {
                const up = await uploadOne(client, files.company_activity_permit, {
                    ownerUserId, mediaCategory: 2, mimeTypeCode: 4,
                });
                uploaded.push(up);
                const { rows: perm } = await client.query(
                    `INSERT INTO nolbir_flutter.institution_business_permits
                        (institution_id, country_code, permit_type, permit_number,
                         issuing_authority_name, media_asset_id, valid_from, verification_status,
                         reviewed_by_user_id, reviewed_at)
                     VALUES ($1, 0, 0, $2, $3, $4, CURRENT_DATE, 1, $5, CURRENT_TIMESTAMP)
                     RETURNING id`,
                    [institutionId, fields.company_activity_permit_number || null,
                        'Belediye (Genesis)', up.media_asset_id, uploadedByUserId]
                );
                results.company_activity_permit = { media_asset_id: up.media_asset_id, permit_id: perm[0].id };
            }

            // Kuruluş sözleşmesi + gazete (institutions.media_id)
            for (const [field, column, numField] of [
                ['incorporation_contract', 'incorporation_contract_media_id', 'incorporation_contract_number'],
                ['trade_registry_gazette', 'trade_registry_gazette_media_id', 'trade_registry_gazette_number'],
            ]) {
                if (!files[field]) continue;
                const up = await uploadOne(client, files[field], {
                    ownerUserId, mediaCategory: 1, mimeTypeCode: 4,
                });
                uploaded.push(up);
                await client.query(
                    `UPDATE nolbir_flutter.institutions
                        SET ${column} = $1, ${column.replace('_media_id', '_number')} = $2
                        WHERE id = $3`,
                    [up.media_asset_id, fields[numField] || null, institutionId]
                );
                results[field] = { media_asset_id: up.media_asset_id, document_number: fields[numField] || null };
            }

            // Adres belgesi (merkez şube)
            if (files.company_address_proof) {
                const up = await uploadOne(client, files.company_address_proof, {
                    ownerUserId, mediaCategory: 2, mimeTypeCode: 4,
                });
                uploaded.push(up);
                await client.query(
                    `UPDATE nolbir_flutter.institution_branches
                        SET address_proof_media_id = $1, address_proof_number = $2
                        WHERE institution_id = $3 AND is_headquarters = true`,
                    [up.media_asset_id, fields.company_address_proof_number || null, institutionId]
                );
                results.company_address_proof = { media_asset_id: up.media_asset_id };
            }

            // Banka yetki belgesi (FINANCIAL_ACTIVITY = permit_type 4)
            if (files.bank_authorization) {
                const up = await uploadOne(client, files.bank_authorization, {
                    ownerUserId, mediaCategory: 2, mimeTypeCode: 4,
                });
                uploaded.push(up);
                const { rows: perm } = await client.query(
                    `INSERT INTO nolbir_flutter.institution_business_permits
                        (institution_id, country_code, permit_type, permit_number,
                         issuing_authority_name, media_asset_id, valid_from, verification_status,
                         reviewed_by_user_id, reviewed_at)
                     VALUES ($1, 0, 4, $2, $3, $4, CURRENT_DATE, 1, $5, CURRENT_TIMESTAMP)
                     RETURNING id`,
                    [institutionId, fields.bank_authorization_number || null,
                        'Türkmenbaşy Döwlet Täjirçilik Banky (TEST)',
                        up.media_asset_id, uploadedByUserId]
                );
                results.bank_authorization = { media_asset_id: up.media_asset_id, permit_id: perm[0].id };
                // partner_banks.agreement_media_id de güncelle
                await client.query(
                    `UPDATE nolbir_flutter.partner_banks
                        SET agreement_media_id = $1::uuid,
                        partner_bank_status = 1,
                        updated_at = CURRENT_TIMESTAMP
                    WHERE id = (
                        SELECT id FROM nolbir_flutter.partner_banks
                        WHERE contracting_institution_id = $2::int
                        AND agreement_media_id IS NULL
                        ORDER BY id LIMIT 1
                    )`,
                    [up.media_asset_id, institutionId]
                );
            }

            // Banka dekontu
            if (files.bank_statement) {
                const up = await uploadOne(client, files.bank_statement, {
                    ownerUserId, mediaCategory: 3, mimeTypeCode: 4,
                });
                uploaded.push(up);
                results.bank_statement = { media_asset_id: up.media_asset_id };
            }

            // docs_completed
            await client.query(
                `UPDATE nolbir_flutter.system_setup_state
                    SET docs_completed = true, docs_completed_at = CURRENT_TIMESTAMP
                  WHERE id = 1`
            );

            await client.query('COMMIT');
            return { institution_id: institutionId, institution_name: inst[0].institution_name, results };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            for (const u of uploaded) {
                await fastify.files.object.remove(u.bucket, u.key).catch(() => { });
            }
            throw err;
        } finally {
            client.release();
        }
    }

    async function uploadPartnerDocs({ companyId, partnerEmail, files, fields, uploadedByUserId }) {
        if (!files.partner_id_document) {
            throw Object.assign(new Error('partner_id_document zorunlu.'), { statusCode: 400, code: 'PARTNER_ID_REQUIRED' });
        }
        const client = await pg().connect();
        const uploaded = [];
        try {
            await client.query('BEGIN');

            const { rows: inst } = await client.query(
                `SELECT id FROM nolbir_flutter.institutions WHERE id = $1 FOR UPDATE`,
                [companyId]
            );
            if (!inst[0]) throw Object.assign(new Error(`Kurum bulunamadı: ${companyId}`), { statusCode: 404 });
            const institutionId = inst[0].id;

            const { rows: sh } = await client.query(
                `SELECT s.id AS shareholder_id, s.user_id, u.email, u.full_name
                   FROM nolbir_flutter.institution_shareholders s
                   JOIN nolbir_flutter.users u ON u.id = s.user_id
                  WHERE s.institution_id = $1 AND s.is_active AND lower(u.email) = $2
                  LIMIT 1`,
                [institutionId, partnerEmail]
            );
            if (!sh[0]) throw Object.assign(new Error(`Aktif ortak bulunamadı: ${partnerEmail}`), { statusCode: 404, code: 'PARTNER_NOT_FOUND' });
            const partnerUserId = sh[0].user_id;

            const documentNumber = String(fields.partner_id_document_number || '').trim();
            if (!documentNumber) throw Object.assign(new Error('partner_id_document_number zorunlu.'), { statusCode: 400 });

            const up = await uploadOne(client, files.partner_id_document, {
                ownerUserId: partnerUserId, mediaCategory: 0, mimeTypeCode: 4,
            });
            uploaded.push(up);

            const verificationLevel = Number(fields.partner_verification_level || 3);
            const documentType = Number(fields.partner_id_document_type || 0);
            const countryCode = Number(fields.partner_id_document_country_code || 0);

            const { rows: ucd } = await client.query(
                `INSERT INTO nolbir_flutter.user_country_documents
                    (user_id, country_code, document_type, document_number,
                     media_asset_id, valid_from, valid_until,
                     verification_status, reviewed_by_user_id, reviewed_at)
                 VALUES ($1, $2, $3, $4, $5, $6, $7, 1, $8, CURRENT_TIMESTAMP)
                 RETURNING id`,
                [partnerUserId, countryCode, documentType, documentNumber,
                    up.media_asset_id,
                    fields.partner_id_document_valid_from || null,
                    fields.partner_id_document_valid_until || null,
                    uploadedByUserId]
            );
            const ucdId = ucd[0].id;

            await client.query(
                `INSERT INTO nolbir_flutter.user_verification_levels
                    (user_id, verification_level, level_status, document_id, verified_at)
                 VALUES ($1, $2, 0, $3, CURRENT_TIMESTAMP)
                 ON CONFLICT (user_id, verification_level) WHERE level_status = 0 DO NOTHING`,
                [partnerUserId, verificationLevel, ucdId]
            );

            await client.query('COMMIT');
            return {
                institution_id: institutionId,
                partner: { user_id: partnerUserId, email: sh[0].email, full_name: sh[0].full_name },
                media_asset_id: up.media_asset_id,
                user_country_document_id: ucdId,
            };
        } catch (err) {
            await client.query('ROLLBACK').catch(() => { });
            for (const u of uploaded) {
                await fastify.files.object.remove(u.bucket, u.key).catch(() => { });
            }
            throw err;
        } finally {
            client.release();
        }
    }

    async function status() {
        const { rows } = await pg().query(
            `SELECT genesis_completed, genesis_completed_at, financial_completed, docs_completed,
                    founder_user_id, platform_institution_id, secondary_institutions
               FROM nolbir_flutter.system_setup_state WHERE id = 1`
        );
        if (!rows[0]) return { genesis_completed: false, companies: [] };

        const { rows: insts } = await pg().query(
            `SELECT i.id, i.institution_name, i.tax_number, i.currency,
                    (SELECT count(*)::int FROM nolbir_flutter.institution_licenses l
                      WHERE l.institution_id = i.id AND l.license_status = 0) AS licenses,
                    (SELECT count(*)::int FROM nolbir_flutter.institution_shareholders s
                      WHERE s.institution_id = i.id AND s.is_active) AS partners,
                    (SELECT count(*)::int FROM nolbir_flutter.wallets w
                      WHERE w.institution_id = i.id AND w.wallet_status <> 2) AS institution_wallets
               FROM nolbir_flutter.institutions i
              WHERE i.is_active AND i.compliance_status = 0
              ORDER BY i.id`
        );
        return {
            genesis_completed: rows[0].genesis_completed,
            genesis_completed_at: rows[0].genesis_completed_at,
            financial_completed: rows[0].financial_completed,
            docs_completed: rows[0].docs_completed,
            founder_user_id: rows[0].founder_user_id,
            platform_institution_id: rows[0].platform_institution_id,
            secondary_institutions: rows[0].secondary_institutions || [],
            companies: insts,
        };
    }

    return { runAll, uploadCompanyDocs, uploadPartnerDocs, status };
}

// Yardımcılar
function round8(n) { return Math.round(Number(n) * 1e8) / 1e8; }
function LEFT_SAFE(s, n) { return s ? String(s).slice(0, n) : null; }

module.exports = genesisService;