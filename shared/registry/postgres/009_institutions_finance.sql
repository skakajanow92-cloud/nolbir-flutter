-- ============================================================================
-- 009_institutions_finance.sql
-- Kurum finans: dış hesaplar, hesap planı, yevmiye, vergi hesapları,
-- vergi dönemleri, tahakkuklar, çıkış hesaplaşmaları, sermaye katkıları,
-- maddi varlıklar, varlık belgeleri, değerlemeler.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Gercek dunya hesaplarini tutar
CREATE TABLE IF NOT EXISTS real_world_accounts (
    id SERIAL PRIMARY KEY,
    owner_institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    owner_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    partner_bank_id INTEGER REFERENCES partner_banks(id) ON DELETE RESTRICT,
    account_code VARCHAR(30) UNIQUE NOT NULL,
    account_name VARCHAR(100) NOT NULL,
    account_type SMALLINT NOT NULL,
    account_role SMALLINT NOT NULL DEFAULT 0,
    country_code SMALLINT NOT NULL,
    bank_name VARCHAR(100) NOT NULL,
    iban_or_account_no VARCHAR(64) NOT NULL,
    account_holder_name VARCHAR(150) NOT NULL,
    currency SMALLINT NOT NULL,
    current_balance DECIMAL(18, 8) DEFAULT 0.00,
    ownership_proof_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    verification_status SMALLINT NOT NULL DEFAULT 0,
    verified_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    verified_at TIMESTAMP WITH TIME ZONE,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_rwa_currency UNIQUE (id, currency),
    CONSTRAINT uq_rwa_iban UNIQUE (country_code, bank_name, iban_or_account_no),
    CONSTRAINT uq_id_owner_inst_id UNIQUE (id, owner_institution_id),
    CONSTRAINT chk_rwa_single_owner CHECK (num_nonnulls(owner_institution_id, owner_user_id) = 1),
    CONSTRAINT chk_rwa_platform_owner CHECK (account_role = 0 OR owner_institution_id IS NOT NULL),
    CONSTRAINT chk_rwa_bank_link CHECK (account_role = 0 OR partner_bank_id IS NOT NULL) );

CREATE TABLE IF NOT EXISTS real_world_account_movements (
    id uuid NOT NULL DEFAULT gen_random_uuid(),
    real_world_account_id integer NOT NULL REFERENCES real_world_accounts(id) ON DELETE RESTRICT,
    direction smallint NOT NULL DEFAULT 0,
    amount numeric(18,8) NOT NULL,
    currency smallint NOT NULL,
    bank_reference VARCHAR(100) NOT NULL,
    value_date date NOT NULL,
    counterparty_name VARCHAR(150),
    counterparty_account VARCHAR(64),
    bank_description text,
    movement_status smallint NOT NULL DEFAULT 0,
    statement_media_id uuid,
    entered_by_user_id integer NOT NULL,
    journal_entry_id uuid,
    created_at timestamp with time zone DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT unq_rwam_bank_ref UNIQUE (real_world_account_id, bank_reference),
    CONSTRAINT fk_rwam_currency FOREIGN KEY (real_world_account_id, currency)
        REFERENCES real_world_accounts (id, currency) ON DELETE RESTRICT,
    CONSTRAINT real_world_account_movements_amount_check CHECK (amount > 0::numeric));

-- Her kurumun kendi hesap plani
CREATE TABLE IF NOT EXISTS chart_of_accounts (
    id SERIAL PRIMARY KEY,
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    account_code VARCHAR(30) NOT NULL,
    account_name VARCHAR(100) NOT NULL,
    account_category SMALLINT NOT NULL,
    currency SMALLINT NOT NULL,
    total_debit DECIMAL(18, 8) DEFAULT 0.00 CHECK (total_debit >= 0),
    total_credit DECIMAL(18, 8) DEFAULT 0.00 CHECK (total_credit >= 0),
    current_balance DECIMAL(18, 8) DEFAULT 0.00,
    real_world_account_id INTEGER REFERENCES real_world_accounts(id) ON DELETE RESTRICT,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_coa_institution_code UNIQUE (institution_id, account_code),
    CONSTRAINT uq_coa_institution_currency UNIQUE (id, institution_id, currency),
    CONSTRAINT uq_coa_id_institution UNIQUE (id, institution_id) );

CREATE TABLE IF NOT EXISTS journal_entries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    entry_number VARCHAR(50) NOT NULL,
    trace_id UUID NOT NULL DEFAULT gen_random_uuid(),
    journal_entry_description TEXT NOT NULL,
    reference_type SMALLINT,
    reference_id UUID,
    journal_entry_status SMALLINT NOT NULL DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_je_institution_number UNIQUE (institution_id, entry_number),
    CONSTRAINT uq_je_id_institution UNIQUE (id, institution_id) );

CREATE TABLE IF NOT EXISTS journal_entry_lines (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    journal_entry_id UUID NOT NULL,
    account_id INTEGER NOT NULL,
    debit_amount DECIMAL(18, 8) DEFAULT 0.00 CHECK (debit_amount >= 0),
    credit_amount DECIMAL(18, 8) DEFAULT 0.00 CHECK (credit_amount >= 0),
    currency SMALLINT NOT NULL,
    line_description TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_jel_entry FOREIGN KEY (journal_entry_id, institution_id)
        REFERENCES journal_entries (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_jel_account FOREIGN KEY (account_id, institution_id, currency)
        REFERENCES chart_of_accounts (id, institution_id, currency) ON DELETE RESTRICT,
    CONSTRAINT chk_debit_credit_mutually_exclusive CHECK (
        (debit_amount > 0 AND credit_amount = 0) OR (credit_amount > 0 AND debit_amount = 0) ) );

-- Sirketlerin vergi hesaplarini tutar
CREATE TABLE IF NOT EXISTS institution_government_tax_accounts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    government_tax_authority_id INTEGER NOT NULL REFERENCES government_tax_authorities(id) ON DELETE RESTRICT,
    chart_account_id INTEGER NOT NULL REFERENCES chart_of_accounts(id) ON DELETE RESTRICT,
    currency SMALLINT NOT NULL,
    accrued_balance DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (accrued_balance >= 0),
    total_accrued_lifetime DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (total_accrued_lifetime >= 0),
    total_remitted_lifetime DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (total_remitted_lifetime >= 0),
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_igta_id_institution UNIQUE (id, institution_id),
    CONSTRAINT uq_igta_id_currency UNIQUE (id, currency),
    CONSTRAINT chk_balance_logic CHECK (accrued_balance = (total_accrued_lifetime - total_remitted_lifetime)),
    CONSTRAINT fk_itga_inst_chart_currency FOREIGN KEY (chart_account_id,institution_id, currency)
        REFERENCES chart_of_accounts (id, institution_id, currency) ON DELETE RESTRICT,
    CONSTRAINT unq_institution_tax_authority_currency UNIQUE (institution_id, government_tax_authority_id, currency) );
CREATE INDEX IF NOT EXISTS idx_igta_institution ON institution_government_tax_accounts(institution_id);
CREATE INDEX IF NOT EXISTS idx_igta_authority ON institution_government_tax_accounts(government_tax_authority_id);
COMMENT ON TABLE institution_government_tax_accounts IS 'Kurumun, kendi ülkesindeki devlete karşı tuttuğu vergi tahakkuk/tahsilat hesabı. Gerçek para hareketi değil, muhasebe bakiyesidir.';

-- Vergi donemleri
CREATE TABLE IF NOT EXISTS tax_filing_periods (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_government_tax_account_id UUID NOT NULL REFERENCES institution_government_tax_accounts(id) ON DELETE RESTRICT,
    period_start DATE NOT NULL,
    period_end DATE NOT NULL,
    due_date DATE NOT NULL,
    currency SMALLINT NOT NULL,
    total_tax_amount DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (total_tax_amount >= 0),
    filing_status SMALLINT NOT NULL DEFAULT 0,
    filed_at TIMESTAMP WITH TIME ZONE,
    filing_reference VARCHAR(100),
    filing_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    filed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_inst_gov_tax_account UNIQUE (id, institution_government_tax_account_id),
    CONSTRAINT fk_igta_currency FOREIGN KEY (institution_government_tax_account_id, currency)
        REFERENCES institution_government_tax_accounts (id, currency) ON DELETE RESTRICT,
    CONSTRAINT chk_tfp_dates CHECK (period_end >= period_start AND due_date >= period_end),
    CONSTRAINT unq_tfp_period UNIQUE (institution_government_tax_account_id, period_start, period_end) );

-- Vergi tahakkuk kayitlari
CREATE TABLE IF NOT EXISTS tax_accruals (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_government_tax_account_id UUID NOT NULL REFERENCES institution_government_tax_accounts(id) ON DELETE RESTRICT,
    tax_rate_rule_id INTEGER REFERENCES tax_rates_and_rules(id) ON DELETE RESTRICT,
    tax_filing_period_id UUID REFERENCES tax_filing_periods(id) ON DELETE RESTRICT,
    branch_id UUID REFERENCES institution_branches(id) ON DELETE RESTRICT,
    accrual_kind SMALLINT NOT NULL DEFAULT 0,
    reversal_of_accrual_id UUID REFERENCES tax_accruals(id) ON DELETE RESTRICT,
    transaction_id UUID NOT NULL,
    transaction_created_at TIMESTAMP WITH TIME ZONE NOT NULL,
    base_amount DECIMAL(18, 8) NOT NULL CHECK (base_amount >= 0),
    tax_amount DECIMAL(18, 8) NOT NULL CHECK (tax_amount >= 0),
    currency SMALLINT NOT NULL,
    journal_entry_id UUID REFERENCES journal_entries(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_igta_currency FOREIGN KEY (institution_government_tax_account_id, currency)
        REFERENCES institution_government_tax_accounts (id, currency) ON DELETE RESTRICT,
    CONSTRAINT chk_ta_reversal CHECK ((accrual_kind = 1) = (reversal_of_accrual_id IS NOT NULL)) );
CREATE INDEX IF NOT EXISTS idx_tax_accruals_account ON tax_accruals(institution_government_tax_account_id);
CREATE INDEX IF NOT EXISTS idx_tax_accruals_transaction ON tax_accruals(transaction_id);
CREATE INDEX IF NOT EXISTS idx_tax_accruals_period ON tax_accruals(tax_filing_period_id);

-- Maddi varlik bilgileri
CREATE TABLE IF NOT EXISTS fixed_assets (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    owner_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    branch_id UUID REFERENCES institution_branches(id) ON DELETE RESTRICT,
    asset_type SMALLINT NOT NULL,
    asset_name VARCHAR(200) NOT NULL,
    description TEXT,
    title_deed_no VARCHAR(100),
    plate_number VARCHAR(20),
    serial_number VARCHAR(100),
    address TEXT,
    latitude DECIMAL(9, 6),
    longitude DECIMAL(9, 6),
    acquisition_value DECIMAL(18, 8) NOT NULL CHECK (acquisition_value > 0),
    acquisition_currency SMALLINT NOT NULL,
    acquisition_date DATE NOT NULL,
    current_book_value DECIMAL(18, 8) NOT NULL CHECK (current_book_value >= 0),
    fixed_asset_status SMALLINT NOT NULL DEFAULT 0,
    disposal_reason TEXT,
    disposed_at TIMESTAMP WITH TIME ZONE,
    is_active BOOLEAN NOT NULL DEFAULT true,
    registered_by_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_fa_branch_inst FOREIGN KEY (branch_id, owner_institution_id)
         REFERENCES institution_branches (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_fa_active_status CHECK (is_active = (fixed_asset_status NOT IN (2,3,4))),
    CONSTRAINT chk_fa_single_owner CHECK (num_nonnulls(owner_institution_id, owner_user_id) = 1),
    CONSTRAINT chk_fa_branch_needs_institution CHECK (branch_id IS NULL OR owner_institution_id IS NOT NULL),
    CONSTRAINT chk_fa_disposal_reason_required CHECK (fixed_asset_status NOT IN (2, 3, 4) OR disposal_reason IS NOT NULL));
CREATE INDEX IF NOT EXISTS idx_fixed_assets_owner_institution ON fixed_assets(owner_institution_id) WHERE owner_institution_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_fixed_assets_owner_user ON fixed_assets(owner_user_id) WHERE owner_user_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_fixed_assets_branch ON fixed_assets(branch_id) WHERE branch_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_fixed_assets_type ON fixed_assets(asset_type);

-- Mal varliklarin evrak kayitlari
CREATE TABLE IF NOT EXISTS fixed_asset_documents (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    fixed_asset_id UUID NOT NULL REFERENCES fixed_assets(id) ON DELETE RESTRICT,
    media_asset_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    uploaded_by_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    document_type SMALLINT NOT NULL,
    document_title VARCHAR(200),
    uploaded_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_fad_asset ON fixed_asset_documents(fixed_asset_id);
CREATE INDEX IF NOT EXISTS idx_fad_type ON fixed_asset_documents(fixed_asset_id, document_type);
COMMENT ON TABLE fixed_asset_documents IS
 'Tapu, ruhsat, ekspertiz raporu, sigorta poliçesi, fatura, sermaye katkı sözleşmesi gibi belgeler — gerçek dosya MinIO''da (media_assets + media_asset_storage_refs, bkz. 19. dosya), burada sadece bağlantı ve tip bilgisi tutulur.';

-- Mal varliklarin degerleme gecmisi
CREATE TABLE IF NOT EXISTS fixed_asset_valuations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    fixed_asset_id UUID NOT NULL REFERENCES fixed_assets(id) ON DELETE RESTRICT,
    valuation_amount DECIMAL(18, 8) NOT NULL CHECK (valuation_amount > 0),
    currency SMALLINT NOT NULL,
    valuation_date DATE NOT NULL,
    valuation_method SMALLINT NOT NULL,
    appraiser_name VARCHAR(150),
    appraisal_document_id UUID NOT NULL REFERENCES fixed_asset_documents(id) ON DELETE RESTRICT,
    notes TEXT,
    recorded_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_fav_fixed_assets UNIQUE (id, fixed_asset_id) );
CREATE INDEX IF NOT EXISTS idx_fa_valuations_asset ON fixed_asset_valuations(fixed_asset_id, valuation_date DESC);

CREATE TABLE IF NOT EXISTS government_tax_remittances (
    id uuid NOT NULL DEFAULT gen_random_uuid(),
    institution_id integer NOT NULL,
    institution_government_tax_account_id uuid NOT NULL,
    tax_filing_period_id uuid,
    real_world_account_id integer NOT NULL,
    movement_id uuid,
    amount numeric(18,8) NOT NULL,
    currency smallint NOT NULL,
    remittance_reference character varying(100) COLLATE pg_catalog."default",
    remittance_media_id uuid,
    journal_entry_id uuid,
    issued_by_user_id integer,
    government_tax_remittance_status smallint NOT NULL DEFAULT 0,
    notes text COLLATE pg_catalog."default",
    created_at timestamp with time zone DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp with time zone DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT government_tax_remittances_pkey PRIMARY KEY (id),
    CONSTRAINT fk_gtr_currency FOREIGN KEY (real_world_account_id, currency)
        REFERENCES real_world_accounts (id, currency) MATCH SIMPLE
        ON UPDATE NO ACTION ON DELETE RESTRICT,
    CONSTRAINT fk_gtr_inst_gov_tax_filing_period FOREIGN KEY (tax_filing_period_id, institution_government_tax_account_id)
        REFERENCES tax_filing_periods (id, institution_government_tax_account_id) MATCH SIMPLE
        ON UPDATE NO ACTION ON DELETE RESTRICT,
    CONSTRAINT fk_gtr_journal FOREIGN KEY (journal_entry_id, institution_id)
        REFERENCES journal_entries (id, institution_id) MATCH SIMPLE
        ON UPDATE NO ACTION ON DELETE RESTRICT,
    CONSTRAINT fk_gtr_rwa FOREIGN KEY (real_world_account_id, institution_id)
        REFERENCES real_world_accounts (id, owner_institution_id) MATCH SIMPLE
        ON UPDATE NO ACTION ON DELETE RESTRICT,
    CONSTRAINT fk_gtr_tax_account FOREIGN KEY (institution_government_tax_account_id, institution_id)
        REFERENCES institution_government_tax_accounts (id, institution_id) MATCH SIMPLE
        ON UPDATE NO ACTION ON DELETE RESTRICT,
    CONSTRAINT government_tax_remittances_amount_check CHECK (amount > 0::numeric))TABLESPACE pg_default;
CREATE INDEX IF NOT EXISTS idx_gtr_status ON government_tax_remittances USING btree
    (government_tax_remittance_status ASC NULLS LAST);
CREATE INDEX IF NOT EXISTS idx_gtr_tax_account ON government_tax_remittances USING btree
    (institution_government_tax_account_id ASC NULLS LAST);

-- Sirket ortaklarinin varlik katki defteri
CREATE TABLE IF NOT EXISTS institution_capital_contributions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    contributor_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    contribution_type SMALLINT NOT NULL,
    cash_amount DECIMAL(18, 8) CHECK (cash_amount > 0),
    cash_currency SMALLINT,
    fixed_asset_id UUID REFERENCES fixed_assets(id) ON DELETE RESTRICT,
    valuation_id UUID REFERENCES fixed_asset_valuations(id) ON DELETE RESTRICT,
    contribution_value DECIMAL(18, 8) NOT NULL CHECK (contribution_value > 0),
    valuation_currency SMALLINT NOT NULL,
    institution_capital_contribution_status SMALLINT NOT NULL DEFAULT 0,
    resolved_at TIMESTAMP WITH TIME ZONE,
    resolution_notes TEXT,
    contributed_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_icc_type_fields CHECK (
        (contribution_type = 0 AND cash_amount IS NOT NULL AND cash_currency IS NOT NULL
            AND fixed_asset_id IS NULL AND valuation_id IS NULL) OR
        (contribution_type = 1 AND fixed_asset_id IS NOT NULL AND valuation_id IS NOT NULL
            AND cash_amount IS NULL AND cash_currency IS NULL)));
CREATE INDEX IF NOT EXISTS idx_icc_institution_status ON institution_capital_contributions(institution_id, institution_capital_contribution_status);
CREATE INDEX IF NOT EXISTS idx_icc_contributor ON institution_capital_contributions(contributor_user_id);
CREATE INDEX IF NOT EXISTS idx_icc_approval ON institution_capital_contributions(approval_id) WHERE approval_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_icc_asset_open ON institution_capital_contributions(fixed_asset_id)
    WHERE fixed_asset_id IS NOT NULL AND institution_capital_contribution_status IN (0, 1);

CREATE TABLE IF NOT EXISTS institution_deposit_requests (
    id uuid NOT NULL DEFAULT gen_random_uuid(),
    institution_id integer NOT NULL,
    requested_by_user_id integer NOT NULL,
    target_real_world_account_id integer NOT NULL,
    source_real_world_account_id integer NOT NULL,
    reference_code character varying(20) COLLATE pg_catalog."default" NOT NULL,
    expected_amount numeric(18,8) NOT NULL,
    currency smallint NOT NULL,
    receipt_media_id uuid,
    declared_sender_name character varying(150) COLLATE pg_catalog."default",
    declared_bank_reference character varying(100) COLLATE pg_catalog."default",
    declared_at timestamp with time zone,
    deposit_request_status smallint NOT NULL DEFAULT 0,
    movement_id uuid,
    credited_amount numeric(18,8),
    verified_by_user_id integer,
    approved_by_user_id integer,
    transaction_id uuid,
    transaction_created_at timestamp with time zone,
    rejection_reason text COLLATE pg_catalog."default",
    expires_at timestamp with time zone NOT NULL,
    created_at timestamp with time zone DEFAULT CURRENT_TIMESTAMP,
    completed_at timestamp with time zone,
    CONSTRAINT institution_deposit_requests_pkey PRIMARY KEY (id),
    CONSTRAINT institution_deposit_requests_reference_code_key UNIQUE (reference_code),
    CONSTRAINT fk_idr_currency FOREIGN KEY (target_real_world_account_id, currency)
        REFERENCES real_world_accounts (id, currency) ON DELETE RESTRICT,
    CONSTRAINT fk_idr_source FOREIGN KEY (source_real_world_account_id, institution_id)
        REFERENCES real_world_accounts (id, owner_institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_idr_mov_cre_amount CHECK (deposit_request_status <> 3 OR movement_id IS NOT NULL AND credited_amount IS NOT NULL AND transaction_id IS NOT NULL),
    CONSTRAINT chk_idr_rej_reason CHECK (deposit_request_status <> 4 OR rejection_reason IS NOT NULL),
    CONSTRAINT chk_idr_two_people CHECK (approved_by_user_id IS NULL OR approved_by_user_id <> verified_by_user_id),
    CONSTRAINT chk_idr_tx_pair CHECK ((transaction_id IS NULL) = (transaction_created_at IS NULL)),
    CONSTRAINT institution_deposit_requests_credited_amount_check CHECK (credited_amount > 0::numeric),
    CONSTRAINT institution_deposit_requests_expected_amount_check CHECK (expected_amount > 0::numeric)) TABLESPACE pg_default;
CREATE INDEX IF NOT EXISTS idx_idr_institution ON institution_deposit_requests USING btree
    (institution_id ASC NULLS LAST, deposit_request_status ASC NULLS LAST);
CREATE UNIQUE INDEX IF NOT EXISTS uq_idr_movement ON institution_deposit_requests USING btree
    (movement_id ASC NULLS LAST) WHERE movement_id IS NOT NULL;

-- Isden ayrilma ortakliktan cikis hesaplasmalari
CREATE TABLE IF NOT EXISTS institution_exit_settlements (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    exit_kind SMALLINT NOT NULL,
    governing_country_code SMALLINT NOT NULL,
    governing_region SMALLINT NOT NULL,
    position_id INTEGER REFERENCES worker_institution_positions(id) ON DELETE RESTRICT,
    shareholder_id INTEGER REFERENCES institution_shareholders(id) ON DELETE RESTRICT,
    exit_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    currency SMALLINT NOT NULL,
    company_value_snapshot DECIMAL(18, 8) CHECK (company_value_snapshot >= 0),
    share_percentage_at_exit NUMERIC(9, 8) CHECK (share_percentage_at_exit > 0 AND share_percentage_at_exit <= 1),
    net_amount DECIMAL(18, 8) NOT NULL DEFAULT 0,
    settlement_status SMALLINT NOT NULL DEFAULT 0,
    prepared_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    reviewed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    reviewed_at TIMESTAMP WITH TIME ZONE,
    accepted_by_leaver_at TIMESTAMP WITH TIME ZONE,
    release_media_asset_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    settlement_notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    completed_at TIMESTAMP WITH TIME ZONE,
    CONSTRAINT uq_ies_currency UNIQUE (id, currency) );
CREATE INDEX IF NOT EXISTS idx_ies_institution_status ON institution_exit_settlements(institution_id, settlement_status);
CREATE INDEX IF NOT EXISTS idx_ies_user ON institution_exit_settlements(user_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_ies_open
    ON institution_exit_settlements(institution_id, user_id, exit_kind) WHERE settlement_status < 4;

COMMIT;