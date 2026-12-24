-- ============================================================================
-- 007_institutions_core.sql
-- Kurum çekirdek: institutions, lisanslar, partner bankalar, şubeler,
-- departmanlar, askıya alma logları, kapatma başvuruları, dağıtım logları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- ANA KURUM / ŞİRKET TABLOSU
CREATE TABLE IF NOT EXISTS institutions (
    id SERIAL PRIMARY KEY,
    institution_name VARCHAR(150) NOT NULL,
    tax_number VARCHAR(50) NOT NULL,
    tax_office VARCHAR(100),
    legal_form SMALLINT NOT NULL DEFAULT 0,
    country_code SMALLINT NOT NULL,
    registration_number VARCHAR(50),
    incorporation_contract_media_id UUID REFERENCES media_assets(id),
    trade_registry_gazette_media_id UUID REFERENCES media_assets(id),
    board_approval_threshold DECIMAL(5,4) NOT NULL DEFAULT 0.5000
        CHECK (board_approval_threshold > 0 AND board_approval_threshold <= 1.0000),
    collateral_stake NUMERIC(18, 8) DEFAULT 0.0000 CHECK (collateral_stake >= 0),
    currency SMALLINT NOT NULL DEFAULT 0,
    reputation_score NUMERIC(5, 2) DEFAULT 1.00 CHECK (reputation_score >= 0),
    is_verified BOOLEAN DEFAULT false,
    incorporation_contract_number VARCHAR(100),
    trade_registry_gazette_number VARCHAR(100),
    verified_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    is_active BOOLEAN NOT NULL DEFAULT true,
    compliance_status SMALLINT NOT NULL DEFAULT 0,
    suspension_reason TEXT,
    suspended_at TIMESTAMP WITH TIME ZONE,
    suspended_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    suspension_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    reactivation_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_txnum_country_code UNIQUE (tax_number,country_code),
    CHECK (is_active = (compliance_status = 0)) );
CREATE INDEX IF NOT EXISTS idx_institutions_compliance ON institutions(compliance_status);
CREATE INDEX IF NOT EXISTS idx_institutions_tax ON institutions(tax_number);
COMMENT ON COLUMN institutions.suspension_approval_id IS 'Askıya alma onayı (approval_type=18)';
COMMENT ON COLUMN institutions.reactivation_approval_id IS 'Askıdan çıkarma onayı (approval_type=19)';

-- Kurum lisanslari
CREATE TABLE IF NOT EXISTS institution_licenses (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    license_type SMALLINT NOT NULL,
    is_exclusive BOOLEAN NOT NULL DEFAULT false,
    country_code SMALLINT,
    license_status SMALLINT NOT NULL DEFAULT 0,
    valid_from DATE NOT NULL,
    valid_until DATE,
    granted_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_il_type FOREIGN KEY (license_type, is_exclusive)
        REFERENCES license_types (license_type, is_exclusive) ON DELETE RESTRICT,
    CONSTRAINT chk_il_dates CHECK (valid_until IS NULL OR valid_until >= valid_from) );
CREATE UNIQUE INDEX IF NOT EXISTS uq_il_exclusive
    ON institution_licenses (license_type, (COALESCE(country_code, -1)))
    WHERE is_exclusive AND license_status IN (0, 1);
CREATE INDEX IF NOT EXISTS idx_il_institution ON institution_licenses(institution_id, license_status);

-- Platformun bankalarla yaptığı anlaşmalar
CREATE TABLE IF NOT EXISTS partner_banks (
    id SERIAL PRIMARY KEY,
    contracting_institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    bank_name VARCHAR(150) NOT NULL,
    country_code SMALLINT NOT NULL,
    bank_license_number VARCHAR(100) NOT NULL,
    bank_license_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    agreement_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    partner_bank_status SMALLINT NOT NULL DEFAULT 0,
    valid_from DATE NOT NULL,
    valid_until DATE,
    created_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    licensed_bank_id INTEGER REFERENCES licensed_banks(id) ON DELETE RESTRICT,
    bank_license_type SMALLINT NOT NULL DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_pb_dates CHECK (valid_until IS NULL OR valid_until >= valid_from),
    CONSTRAINT chk_pb_active_needs_media CHECK (partner_bank_status <> 1 OR
        (agreement_media_id IS NOT NULL AND licensed_bank_id IS NOT NULL)),
    CONSTRAINT uq_pb_institution_bank
        UNIQUE (contracting_institution_id, country_code, bank_license_number) );

-- Kurumların Şube listeleri
CREATE TABLE IF NOT EXISTS institution_branches (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    branch_code VARCHAR(30) NOT NULL,
    branch_name VARCHAR(150) NOT NULL,
    branch_type SMALLINT NOT NULL DEFAULT 0,
    country_code SMALLINT NOT NULL,
    manager_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    requested_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    institution_branch_address TEXT,
    is_headquarters BOOLEAN NOT NULL DEFAULT false,
    latitude DECIMAL(9, 6),
    longitude DECIMAL(9, 6),
    address_proof_number VARCHAR(100),
    address_proof_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    local_tax_number VARCHAR(50),
    local_tax_office VARCHAR(100),
    local_registration_number VARCHAR(50),
    local_registration_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    suspension_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    reactivation_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    suspension_reason TEXT,
    suspended_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    suspended_at TIMESTAMP WITH TIME ZONE,
    verified_at TIMESTAMP WITH TIME ZONE,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_branch_type_valid CHECK (branch_type BETWEEN 0 AND 7),
    CONSTRAINT chk_branch_type_hq_consistency CHECK ( (is_headquarters = true AND branch_type = 0) OR
        (is_headquarters = false AND branch_type BETWEEN 1 AND 7) ),
    CONSTRAINT uk_branch_id_institution UNIQUE (id, institution_id),
    CONSTRAINT unq_institution_branch_code UNIQUE (institution_id, branch_code),
    CONSTRAINT uq_branch_local_tax UNIQUE (country_code, local_tax_number) );
CREATE INDEX IF NOT EXISTS idx_branches_institution ON institution_branches(institution_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_branches_one_hq ON institution_branches(institution_id) WHERE is_headquarters;
CREATE INDEX IF NOT EXISTS idx_branches_type ON institution_branches(institution_id, branch_type, is_active);
COMMENT ON COLUMN institution_branches.branch_type IS
    'Şube türü: 0=HEADQUARTERS, 1=RETAIL_STORE, 2=SALES_OFFICE, 3=FACTORY, 4=PRODUCTION_FACILITY, 5=WAREHOUSE, 6=SERVICE_CENTER, 7=ONLINE';
COMMENT ON COLUMN institution_branches.suspension_approval_id IS 'Şube askıya alma onayı (approval_type=24)';
COMMENT ON COLUMN institution_branches.reactivation_approval_id IS 'Şube askıdan çıkarma onayı (approval_type=25)';

-- Kurum departmanlari
CREATE TABLE IF NOT EXISTS institution_departments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    branch_id UUID REFERENCES institution_branches(id) ON DELETE RESTRICT,
    department_code VARCHAR(30) NOT NULL,
    department_name VARCHAR(150) NOT NULL,
    department_type SMALLINT NOT NULL DEFAULT 0,
    parent_department_id UUID REFERENCES institution_departments(id) ON DELETE RESTRICT,
    manager_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_dept_institution_branch_code UNIQUE (institution_id, branch_id, department_code),
    CONSTRAINT uq_dept_id_institution UNIQUE (id, institution_id),
    CONSTRAINT fk_dept_branch_institution FOREIGN KEY (branch_id, institution_id)
        REFERENCES institution_branches(id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_dept_parent_institution FOREIGN KEY (parent_department_id, institution_id)
            REFERENCES institution_departments(id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_dept_type_valid CHECK (department_type BETWEEN 0 AND 9),
    CONSTRAINT chk_dept_parent_not_self CHECK (parent_department_id IS NULL OR parent_department_id <> id));
CREATE INDEX IF NOT EXISTS idx_dept_institution ON institution_departments(institution_id, is_active);
CREATE INDEX IF NOT EXISTS idx_dept_branch ON institution_departments(branch_id, is_active) WHERE branch_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_dept_parent ON institution_departments(parent_department_id) WHERE parent_department_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_dept_manager ON institution_departments(manager_user_id) WHERE manager_user_id IS NOT NULL;
COMMENT ON COLUMN institution_departments.department_type IS
    '0=OPERATIONS, 1=SALES, 2=FINANCE, 3=HR, 4=PRODUCTION, 5=LOGISTICS, 6=IT, 7=COMPLIANCE, 8=MANAGEMENT, 9=OTHER';

-- Askıya alma / reactivation geçmişi
CREATE TABLE IF NOT EXISTS institution_suspension_log (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    action_type SMALLINT NOT NULL,
    previous_status SMALLINT NOT NULL,
    new_status SMALLINT NOT NULL,
    reason TEXT,
    effective_from TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    effective_until TIMESTAMP WITH TIME ZONE,
    performed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_isl_institution ON institution_suspension_log(institution_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_isl_approval ON institution_suspension_log(approval_id) WHERE approval_id IS NOT NULL;
COMMENT ON TABLE institution_suspension_log IS
    'Kurum askıya alma ve askıdan çıkarma geçmişi. Approval ile ilişkili.';

-- Şube askıya alma log
CREATE TABLE IF NOT EXISTS branch_suspension_log (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    branch_id UUID NOT NULL REFERENCES institution_branches(id) ON DELETE RESTRICT,
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    action_type SMALLINT NOT NULL,
    previous_status BOOLEAN NOT NULL,
    new_status BOOLEAN NOT NULL,
    reason TEXT,
    effective_until TIMESTAMP WITH TIME ZONE,
    performed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_bsl_branch ON branch_suspension_log(branch_id, created_at DESC);
COMMENT ON TABLE branch_suspension_log IS 'Şube askıya alma/çıkarma geçmişi (platform kararı).';

-- Kurum kapatma basvurulari
CREATE TABLE IF NOT EXISTS institution_closure_applications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    approval_id UUID UNIQUE REFERENCES approvals(id) ON DELETE RESTRICT,
    internal_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    external_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    closure_path SMALLINT NOT NULL DEFAULT 0,
    initiated_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    reason TEXT NOT NULL,
    institution_closure_application_status SMALLINT NOT NULL DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    approved_at TIMESTAMP WITH TIME ZONE,
    closed_at TIMESTAMP WITH TIME ZONE,
    CONSTRAINT uq_ica_institution UNIQUE (id, institution_id),
    CONSTRAINT chk_ica_path CHECK (closure_path IN (0, 1, 2, 3, 4)),
    CONSTRAINT chk_ica_initiator_matches_path CHECK (
        (closure_path = 0 AND initiated_by_user_id IS NOT NULL AND approval_id IS NOT NULL) OR
        (closure_path = 1 AND initiated_by_user_id IS NULL AND approval_id IS NULL) OR
        (closure_path = 2 AND initiated_by_user_id IS NOT NULL) ) );
CREATE UNIQUE INDEX IF NOT EXISTS uq_institution_closure_open
    ON institution_closure_applications (institution_id) WHERE institution_closure_application_status IN (0, 1);
CREATE INDEX IF NOT EXISTS idx_institution_closure_institution ON institution_closure_applications(institution_id);
COMMENT ON COLUMN institution_closure_applications.internal_approval_id IS
    'İç onay: ortakların oy birliği (approval_type=3). Yol 2 (platform zorunlu) için NULL.';
COMMENT ON COLUMN institution_closure_applications.external_approval_id IS
    'Dış onay: platform moderatörlerinin onayı (approval_type=17)';

-- Kapatmada ortaklara yapilan dagitim kayitlari
CREATE TABLE IF NOT EXISTS institution_closure_distribution_log (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    application_id UUID NOT NULL REFERENCES institution_closure_applications(id) ON DELETE RESTRICT,
    shareholder_id INTEGER,
    user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    distribution_type SMALLINT NOT NULL DEFAULT 0,
    currency SMALLINT NOT NULL,
    distributed_amount DECIMAL(18, 8) NOT NULL CHECK (distributed_amount > 0),
    equity_percentage_at_closure NUMERIC(9, 8),
    fixed_asset_id UUID,
    valuation_id UUID,
    transaction_id UUID,
    transaction_created_at TIMESTAMP WITH TIME ZONE,
    is_unclaimed BOOLEAN NOT NULL DEFAULT false,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    --CONSTRAINT fk_icdl_transaction FOREIGN KEY (transaction_id, transaction_created_at)
        --REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT fk_icdl_closure_institution FOREIGN KEY (application_id, institution_id)
         REFERENCES institution_closure_applications (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_icdl_tx_pair CHECK ((transaction_id IS NULL) = (transaction_created_at IS NULL)),
    CONSTRAINT chk_icdl_asset CHECK (distribution_type = 0 OR (fixed_asset_id IS NOT NULL AND valuation_id IS NOT NULL)),
    CONSTRAINT chk_icdl_recipient CHECK (is_unclaimed OR (shareholder_id IS NOT NULL AND user_id IS NOT NULL)) );
CREATE INDEX IF NOT EXISTS idx_closure_dist_institution ON institution_closure_distribution_log(institution_id);
CREATE INDEX IF NOT EXISTS idx_closure_dist_unclaimed ON institution_closure_distribution_log(is_unclaimed) WHERE is_unclaimed = true;
-- NOT: shareholder_id, fixed_asset_id, valuation_id FK'leri 009 ve 099'da eklenir.

-- Sube kapatma detaylari (approvals ile 1:1)
CREATE TABLE IF NOT EXISTS institution_branch_closure_details (
    approval_id UUID PRIMARY KEY REFERENCES approvals(id) ON DELETE RESTRICT,
    internal_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    external_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    requested_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    closure_path SMALLINT NOT NULL DEFAULT 0,
    branch_id UUID NOT NULL,
    reason TEXT NOT NULL,
    is_open BOOLEAN NOT NULL DEFAULT TRUE,
    approved_at TIMESTAMP WITH TIME ZONE,
    closed_at TIMESTAMP WITH TIME ZONE,
    CONSTRAINT fk_ibcd_branch FOREIGN KEY (branch_id, institution_id)
        REFERENCES institution_branches (id, institution_id) ON DELETE RESTRICT );
CREATE UNIQUE INDEX IF NOT EXISTS uq_branch_closure_open ON institution_branch_closure_details(branch_id) WHERE is_open;
CREATE INDEX IF NOT EXISTS idx_ibcd_institution ON institution_branch_closure_details(institution_id);
COMMENT ON COLUMN institution_branch_closure_details.internal_approval_id IS
    'İç onay: kurul oyu (approval_type=2) — gönüllü kapatma';
COMMENT ON COLUMN institution_branch_closure_details.external_approval_id IS
    'Dış onay: platform moderatörlerinin onayı (approval_type=23)';
COMMENT ON COLUMN institution_branch_closure_details.closure_path IS '0=kurul kararı, 2=platform zorunlu';

COMMIT;