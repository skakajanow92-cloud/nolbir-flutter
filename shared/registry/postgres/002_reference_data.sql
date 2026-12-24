-- ============================================================================
-- 002_reference_data.sql
-- Referans veriler: para birimleri, vergi kurumları, lisans türleri,
-- lisanslı bankalar, kur kaynakları, analitik metrik türleri.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Sistemin gecerli para birimlerinin anlik aktivlik kaydini tutar
CREATE TABLE IF NOT EXISTS supported_currencies (
    currency_code SMALLINT PRIMARY KEY,
    currency_name VARCHAR(50) NOT NULL,
    decimal_places SMALLINT NOT NULL DEFAULT 2 CHECK (decimal_places BETWEEN 0 AND 8),
    wallet_columns_provisioned BOOLEAN NOT NULL DEFAULT false,
    is_active BOOLEAN NOT NULL DEFAULT true,
    notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP);
COMMENT ON TABLE supported_currencies IS 'Sistemde işlem görebilecek para birimlerinin TEK doğruluk kaynağı. Dinamik SQL üreten her fonksiyon, kolon adını kurmadan önce buraya karşı doğrulama yapmak ZORUNDADIR.';
COMMENT ON COLUMN supported_currencies.wallet_columns_provisioned IS 'true olmadan bu para birimiyle hiçbir cüzdan hareketi yapılamaz — kolonun fiziksel olarak var olduğunun garantisidir.';

-- Ulke bazli vergi kuruluslarinin bilgilerini tutar
CREATE TABLE IF NOT EXISTS government_tax_authorities (
    id SERIAL PRIMARY KEY,
    country_code SMALLINT NOT NULL,
    authority_name VARCHAR(150) NOT NULL,
    tax_office_code VARCHAR(50),
    accepted_currency SMALLINT NOT NULL,
    official_iban_or_account_no VARCHAR(64),
    is_active BOOLEAN NOT NULL DEFAULT true,
    notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_gta_country ON government_tax_authorities(country_code);
COMMENT ON TABLE government_tax_authorities IS
 'Ülkeden bağımsız, parametrik devlet/vergi dairesi tanım tablosu. Yeni ülke = yeni satır.';

-- Ulke bazli vergi kurallarini ve miktarini tutar
CREATE TABLE IF NOT EXISTS tax_rates_and_rules (
    id SERIAL PRIMARY KEY,
    country_code SMALLINT NOT NULL,
    tax_authority_id INTEGER REFERENCES government_tax_authorities(id) ON DELETE RESTRICT,
    state_or_region SMALLINT,
    tax_type SMALLINT NOT NULL,
    category_code SMALLINT,
    tax_rate NUMERIC(5, 4) NOT NULL CHECK (tax_rate >= 0.0000 AND tax_rate <= 1.0000),
    is_withholding BOOLEAN DEFAULT FALSE,
    is_active BOOLEAN DEFAULT TRUE,
    effective_from DATE NOT NULL,
    effective_until DATE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_tax_effective_dates CHECK (effective_until IS NULL OR effective_until >= effective_from) );
CREATE INDEX IF NOT EXISTS idx_tax_lookup ON tax_rates_and_rules (country_code, tax_type, is_active);
COMMENT ON TABLE tax_rates_and_rules IS 'Jurisdiction and vertical specific tax calculation rules for automatic ledger splitting.';

-- Lisans turleri
CREATE TABLE IF NOT EXISTS license_types (
    license_type SMALLINT PRIMARY KEY,
    is_exclusive BOOLEAN NOT NULL DEFAULT false,
    CONSTRAINT uq_license_type_exclusive UNIQUE (license_type, is_exclusive) );

-- Lisansli banka beyaz listesi (partner_banks icin referans)
CREATE TABLE IF NOT EXISTS licensed_banks (
    id SERIAL PRIMARY KEY,
    country_code SMALLINT NOT NULL,
    bank_name VARCHAR(150) NOT NULL,
    bank_license_number VARCHAR(100) NOT NULL,
    bank_license_type SMALLINT NOT NULL DEFAULT 0,
    license_media_id UUID,
    swift_code VARCHAR(20),
    is_active BOOLEAN NOT NULL DEFAULT true,
    notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_licensed_bank UNIQUE (country_code, bank_license_number) );
CREATE INDEX IF NOT EXISTS idx_lb_country_active
    ON licensed_banks (country_code, is_active);
COMMENT ON TABLE licensed_banks IS
    'Ülke bazlı lisanslı banka beyaz listesi. partner_banks bu listeden seçilir.';
-- NOT: license_media_id FK'si media_assets dosyasından sonra 099_post_links.sql'de eklenir.

-- Metrik turleri (enum_maps.json'a da eklenmeli)
CREATE TABLE IF NOT EXISTS analytics_metric_types (
    metric_code SMALLINT PRIMARY KEY,
    metric_key TEXT UNIQUE NOT NULL,
    display_name TEXT NOT NULL,
    description TEXT,
    source_tables TEXT[],
    aggregation_period TEXT NOT NULL DEFAULT 'MONTHLY',
    is_public BOOLEAN NOT NULL DEFAULT false,
    is_active BOOLEAN NOT NULL DEFAULT true
);

-- Hakemlik kurallari turunu tutar
CREATE TABLE IF NOT EXISTS jurisdiction_rule_types (
    rule_code SMALLINT PRIMARY KEY,
    rule_domain SMALLINT NOT NULL,
    description TEXT,
    parameter_schema JSONB NOT NULL  );

-- Kur kaynaklari (partner_banks FK'si 099_post_links.sql'de eklenir)
CREATE TABLE IF NOT EXISTS exchange_rate_sources (
    id SERIAL PRIMARY KEY,
    country_code SMALLINT NOT NULL,
    source_type SMALLINT NOT NULL DEFAULT 0,
    source_name VARCHAR(150) NOT NULL,
    partner_bank_id INTEGER,
    priority SMALLINT NOT NULL DEFAULT 0,
    max_rate_age_seconds INTEGER NOT NULL CHECK (max_rate_age_seconds > 0),
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_ers_country ON exchange_rate_sources(country_code, is_active, priority);

-- Sistemin farkli durumlarini yonetmek icin hizli yonetim bayraklari
CREATE TABLE IF NOT EXISTS system_feature_flags (
    id SERIAL PRIMARY KEY,
    feature_key SMALLINT UNIQUE NOT NULL,
    is_enabled BOOLEAN NOT NULL DEFAULT true,
    rules_json JSONB DEFAULT '{}'::jsonb,
    description TEXT,
    updated_by_user_id INTEGER,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_feature_flags_key ON system_feature_flags (feature_key);
COMMENT ON TABLE system_feature_flags IS
 'Dynamic kill-switches and operational feature toggles for high availability.';
-- NOT: updated_by_user_id FK'si users dosyasından sonra 099_post_links.sql'de eklenir.

COMMIT;