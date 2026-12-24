-- ============================================================================
-- 010_institutions_reputation.sql
-- Kurum SLA, itibar skorları, işletme kuralları, uyum kontrolleri,
-- imtiyaz eşikleri, veri paylaşım izinleri.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Sirketlerin performans bilgileri
CREATE TABLE IF NOT EXISTS institution_sla_metrics (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id),
    metric_type SMALLINT NOT NULL,
    target_value NUMERIC(12, 4) NOT NULL,
    actual_value NUMERIC(12, 4) NOT NULL,
    unit_of_measure SMALLINT NOT NULL,
    is_violated BOOLEAN NOT NULL DEFAULT FALSE,
    penalty_amount NUMERIC(18, 8) DEFAULT 0.00 CHECK (penalty_amount >= 0),
    penalty_currency SMALLINT DEFAULT 0,
    measured_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    notes TEXT );
CREATE INDEX IF NOT EXISTS idx_sla_violated ON institution_sla_metrics (is_violated) WHERE is_violated IS TRUE;
COMMENT ON TABLE institution_sla_metrics IS 'Operational SLA compliance records and automatic penalty calculations.';

-- Kurumlarin kategori bazli itibar ve uyum skorlari
CREATE TABLE IF NOT EXISTS institution_domain_reputations (
    id SERIAL PRIMARY KEY,
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    category_code SMALLINT NOT NULL,
    total_rating_count INTEGER DEFAULT 0 CHECK (total_rating_count >= 0),
    average_score DECIMAL(3, 2) DEFAULT 5.00 CHECK (average_score BETWEEN 1.00 AND 5.00),
    compliance_score DECIMAL(5, 2) DEFAULT 100.00 CHECK (compliance_score BETWEEN 0.00 AND 100.00),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT unq_inst_app_category_reputation UNIQUE (institution_id, category_code) );

-- Ana kullanicilarin kategori bazli itibar skorlari
CREATE TABLE IF NOT EXISTS user_domain_reputations (
    id SERIAL PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    category_code SMALLINT NOT NULL,
    total_rating_count INTEGER DEFAULT 0 CHECK (total_rating_count >= 0),
    average_score DECIMAL(3, 2) DEFAULT 0.00 CHECK (average_score BETWEEN 1.00 AND 5.00),
    credit_trust_score DECIMAL(5, 2) DEFAULT 100.00 CHECK (credit_trust_score BETWEEN 0.00 AND 100.00),
    badge_level SMALLINT NOT NULL DEFAULT 0,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT unq_user_category_reputation UNIQUE (user_id, category_code) );

-- Sirket calisanlarinin kategori bazli itibar skorlari
CREATE TABLE IF NOT EXISTS worker_domain_reputations (
    id SERIAL PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    category_code SMALLINT NOT NULL,
    total_rating_count INTEGER DEFAULT 0 CHECK (total_rating_count >= 0),
    average_score DECIMAL(3, 2) DEFAULT 0.00 CHECK (average_score BETWEEN 1.00 AND 5.00),
    credit_trust_score DECIMAL(5, 2) DEFAULT 100.00 CHECK (credit_trust_score BETWEEN 0.00 AND 100.00),
    badge_level SMALLINT NOT NULL DEFAULT 0,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT unq_worker_category_reputation UNIQUE (user_id, category_code) );

-- Sistemin Sirketler icin kural seti
CREATE TABLE IF NOT EXISTS institution_operating_rules (
    id SERIAL PRIMARY KEY,
    category_code SMALLINT,
    rule_key SMALLINT NOT NULL,
    rule_value JSONB NOT NULL DEFAULT '{}'::jsonb,
    is_mandatory BOOLEAN NOT NULL DEFAULT true,
    description TEXT,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT unq_operating_rule UNIQUE (category_code, rule_key) );
CREATE INDEX IF NOT EXISTS idx_operating_rules_lookup ON institution_operating_rules(category_code, is_active);

-- Sirketlerin kural seti loglari
CREATE TABLE IF NOT EXISTS institution_compliance_checks (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    branch_id UUID REFERENCES institution_branches(id) ON DELETE RESTRICT,
    recorded_by_user_id INTEGER REFERENCES users(id)  ON DELETE RESTRICT,
    rule_id INTEGER NOT NULL REFERENCES institution_operating_rules(id) ON DELETE RESTRICT,
    check_result SMALLINT NOT NULL,
    details JSONB DEFAULT '{}'::jsonb,
    checked_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_icc_inst_branch FOREIGN KEY (branch_id, institution_id)
         REFERENCES institution_branches (id, institution_id) ON DELETE RESTRICT );
CREATE INDEX IF NOT EXISTS idx_compliance_institution ON institution_compliance_checks(institution_id, checked_at DESC);
CREATE INDEX IF NOT EXISTS idx_compliance_result ON institution_compliance_checks(check_result) WHERE check_result <> 0;

-- Kurumlarin hak kazanabilecegi imtiyaz esikleri
CREATE TABLE IF NOT EXISTS institution_privilege_tiers (
    id SERIAL PRIMARY KEY,
    category_code SMALLINT,
    tier_code SMALLINT NOT NULL,
    basis SMALLINT NOT NULL DEFAULT 0,
    min_threshold DECIMAL(18, 2) NOT NULL,
    min_rating_count INTEGER NOT NULL DEFAULT 0 CHECK (min_rating_count >= 0),
    effect_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    description TEXT NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT unq_privilege_tier UNIQUE NULLS NOT DISTINCT (category_code, tier_code) );
CREATE INDEX IF NOT EXISTS idx_privilege_tiers_lookup ON institution_privilege_tiers(category_code, is_active);

-- Kurumlarin kazandigi imtiyazlarin gecmisi
CREATE TABLE IF NOT EXISTS institution_privilege_grants (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    tier_id INTEGER NOT NULL REFERENCES institution_privilege_tiers(id) ON DELETE RESTRICT,
    achieved_score DECIMAL(18, 2) NOT NULL,
    achieved_rating_count INTEGER NOT NULL,
    is_current BOOLEAN NOT NULL DEFAULT true,
    granted_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    revoked_at TIMESTAMP WITH TIME ZONE );
CREATE INDEX IF NOT EXISTS idx_privilege_grants_institution ON institution_privilege_grants(institution_id, is_current);
CREATE INDEX IF NOT EXISTS idx_privilege_grants_tier ON institution_privilege_grants(tier_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_current_privilege_grant
ON institution_privilege_grants (institution_id, tier_id) WHERE is_current = true;

-- Analiz sirketi icin veri degisim defteri
CREATE TABLE IF NOT EXISTS institution_data_exchange_grants (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    source_institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    consumer_institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    metric_key SMALLINT NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT true,
    granted_by_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    granted_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP,
    revoked_at TIMESTAMP WITH TIME ZONE,
    approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    notes TEXT,
    CONSTRAINT chk_no_self_grant CHECK (source_institution_id <> consumer_institution_id),
    CONSTRAINT uq_grant UNIQUE (source_institution_id, consumer_institution_id, metric_key)
);

-- Sirket kurma basvuru bilgileri
CREATE TABLE IF NOT EXISTS institution_formation_applications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    applicant_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    institution_name VARCHAR(150) NOT NULL,
    tax_number VARCHAR(50) NOT NULL,
    tax_office VARCHAR(100),
    country_code SMALLINT NOT NULL,
    registration_number VARCHAR(50),
    legal_form SMALLINT NOT NULL DEFAULT 0,
    board_approval_threshold DECIMAL(5,4) NOT NULL DEFAULT 0.5000
        CHECK (board_approval_threshold > 0 AND board_approval_threshold <= 1.0000),
    office_address TEXT NOT NULL,
    office_latitude DECIMAL(9, 6),
    office_longitude DECIMAL(9, 6),
    applicant_phone VARCHAR(20),
    currency_code SMALLINT,
    licenses SMALLINT[] NOT NULL DEFAULT '{}',
    wallet_currencies SMALLINT[] NOT NULL DEFAULT '{}',
    partner_banks JSONB NOT NULL DEFAULT '[]'::jsonb,
    partners JSONB NOT NULL DEFAULT '[]'::jsonb,
    bank_accounts JSONB NOT NULL DEFAULT '[]'::jsonb,
    fixed_assets JSONB NOT NULL DEFAULT '[]'::jsonb,
    internal_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    external_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    incorporation_contract_media_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    trade_registry_gazette_media_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    institution_formation_application_status SMALLINT NOT NULL DEFAULT 0,
    reviewed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    rejection_reason TEXT,
    created_institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    reviewed_at TIMESTAMP WITH TIME ZONE,
    CONSTRAINT chk_ifa_rejection_reason CHECK (institution_formation_application_status <> 2 OR rejection_reason IS NOT NULL) );
CREATE UNIQUE INDEX IF NOT EXISTS uq_ifa_pending_tax_number
    ON institution_formation_applications (country_code,tax_number) WHERE institution_formation_application_status = 0;
CREATE INDEX IF NOT EXISTS idx_ifa_applicant ON institution_formation_applications(applicant_user_id);
CREATE INDEX IF NOT EXISTS idx_ifa_pending ON institution_formation_applications(institution_formation_application_status) WHERE institution_formation_application_status = 0;
COMMENT ON COLUMN institution_formation_applications.currency_code IS 'Kurumun ana para birimi (NULL ise ülkenin tek vergi dairesi para birimi)';
COMMENT ON COLUMN institution_formation_applications.licenses IS 'Başvuruda talep edilen lisans kodları (license_types.license_type)';
COMMENT ON COLUMN institution_formation_applications.partners IS 'JSONB array: [{user_id, contribution_percentage, position_type, board_member}]';
COMMENT ON COLUMN institution_formation_applications.bank_accounts IS 'JSONB array: [{currency_code, account_role, initial_balance}]';
COMMENT ON COLUMN institution_formation_applications.fixed_assets IS 'JSONB array: [{asset_type, asset_name, acquisition_value, currency_code, acquisition_date}]';
COMMENT ON COLUMN institution_formation_applications.wallet_currencies IS
    'Sermaye dışındaki ek cüzdan para birimleri. Ana para birimi her zaman zorunlu.';
COMMENT ON COLUMN institution_formation_applications.partner_banks IS
    'JSONB array: [{licensed_bank_id, bank_license_media_id, valid_from, valid_until, notes}]';
COMMENT ON COLUMN institution_formation_applications.internal_approval_id IS
    'İç onay: ortakların/kurucuların oy birliği (approval_type=0)';
COMMENT ON COLUMN institution_formation_applications.external_approval_id IS
    'Dış onay: platform moderatörlerinin onayı (approval_type=14)';

-- Sirkete sube acma basvurulari
CREATE TABLE IF NOT EXISTS institution_branch_applications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    applicant_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    branch_code VARCHAR(30) NOT NULL,
    branch_name VARCHAR(150) NOT NULL,
    country_code SMALLINT NOT NULL,
    address TEXT NOT NULL,
    latitude DECIMAL(9, 6),
    longitude DECIMAL(9, 6),
    local_tax_number VARCHAR(50),
    local_tax_office VARCHAR(100),
    local_registration_number VARCHAR(50),
    internal_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    external_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    local_registration_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    address_proof_media_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    institution_branch_application_status SMALLINT NOT NULL DEFAULT 0,
    reviewed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    rejection_reason TEXT,
    created_branch_id UUID REFERENCES institution_branches(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    reviewed_at TIMESTAMP WITH TIME ZONE,
    CONSTRAINT chk_iba_rejection_reason CHECK (institution_branch_application_status <> 2 OR rejection_reason IS NOT NULL) );
CREATE UNIQUE INDEX IF NOT EXISTS uq_iba_pending_branch_code
    ON institution_branch_applications (institution_id, branch_code) WHERE institution_branch_application_status = 0;
CREATE INDEX IF NOT EXISTS idx_iba_institution ON institution_branch_applications(institution_id);
CREATE INDEX IF NOT EXISTS idx_iba_pending ON institution_branch_applications(institution_branch_application_status) WHERE institution_branch_application_status = 0;
COMMENT ON COLUMN institution_branch_applications.internal_approval_id IS
    'İç onay: kurul üyelerinin oyu (approval_type=1)';
COMMENT ON COLUMN institution_branch_applications.external_approval_id IS
    'Dış onay: platform moderatörlerinin onayı (approval_type=15)';

-- Sube icin ek vergi hesaplari
CREATE TABLE IF NOT EXISTS branch_tax_accounts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    branch_id UUID NOT NULL REFERENCES institution_branches(id) ON DELETE RESTRICT,
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    government_tax_authority_id INTEGER NOT NULL
        REFERENCES government_tax_authorities(id) ON DELETE RESTRICT,
    chart_account_id INTEGER NOT NULL,
    currency SMALLINT NOT NULL,
    accrued_balance DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (accrued_balance >= 0),
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_bta_branch_inst FOREIGN KEY (branch_id, institution_id)
        REFERENCES institution_branches(id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_bta_chart FOREIGN KEY (chart_account_id, institution_id, currency)
        REFERENCES chart_of_accounts(id, institution_id, currency) ON DELETE RESTRICT,
    CONSTRAINT uq_bta_branch_authority_currency
        UNIQUE (branch_id, government_tax_authority_id, currency) );
CREATE INDEX IF NOT EXISTS idx_bta_branch ON branch_tax_accounts(branch_id);
CREATE INDEX IF NOT EXISTS idx_bta_institution ON branch_tax_accounts(institution_id);
COMMENT ON TABLE branch_tax_accounts IS
    'Şube bazlı vergi hesapları (farklı ülke/eyalet için). Kurumun ana vergi hesabından ayrıdır.';

-- Sirketlerin izin ve ruhsat bilgileri
CREATE TABLE IF NOT EXISTS institution_business_permits (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    branch_id UUID,
    country_code SMALLINT NOT NULL,
    permit_type SMALLINT NOT NULL,
    permit_number VARCHAR(100),
    issuing_authority_name VARCHAR(150) NOT NULL,
    media_asset_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    valid_from DATE,
    valid_until DATE,
    verification_status SMALLINT NOT NULL DEFAULT 0,
    reviewed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    reviewed_at TIMESTAMP WITH TIME ZONE,
    rejection_reason TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_ibp_id_institution UNIQUE (id, institution_id),
    CONSTRAINT fk_ibp_branch FOREIGN KEY (branch_id, institution_id)
        REFERENCES institution_branches (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_ibp_dates CHECK (valid_until IS NULL OR valid_from IS NULL OR valid_until >= valid_from) );
CREATE INDEX IF NOT EXISTS idx_ibp_institution ON institution_business_permits(institution_id, permit_type, verification_status);
CREATE INDEX IF NOT EXISTS idx_ibp_expiry ON institution_business_permits(valid_until) WHERE valid_until IS NOT NULL;

CREATE TABLE IF NOT EXISTS reserve_reconciliations (
    id uuid NOT NULL DEFAULT gen_random_uuid(),
    real_world_account_id INTEGER NOT NULL REFERENCES real_world_accounts(id) ON DELETE RESTRICT,
    as_of_date date NOT NULL,
    bank_reported_balance numeric(18,8) NOT NULL,
    ledger_balance numeric(18,8) NOT NULL,
    difference numeric(18,8) GENERATED ALWAYS AS ((bank_reported_balance - ledger_balance)) STORED,
    statement_media_id uuid NOT NULL,
    reconciliation_status smallint NOT NULL DEFAULT 0,
    performed_by_user_id integer NOT NULL,
    approved_by_user_id integer,
    notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT reserve_reconciliations_pkey PRIMARY KEY (id),
    CONSTRAINT uq_rr_account_date UNIQUE (real_world_account_id, as_of_date),
    CONSTRAINT chk_reconciliation_status CHECK (reconciliation_status <> 1 OR difference = 0::numeric),
    CONSTRAINT chk_rr_two_people CHECK (approved_by_user_id IS NULL OR approved_by_user_id <> performed_by_user_id) );

COMMIT;