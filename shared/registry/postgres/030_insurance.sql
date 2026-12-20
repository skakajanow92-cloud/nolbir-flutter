-- ============================================================================
-- 030_insurance.sql
-- Sigorta poliçeleri, lehtarlar, prim ödemeleri, hasarlar, kanıtlar,
-- karar geçmişi, tazminat ödemeleri.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Sigorta policesi
CREATE TABLE IF NOT EXISTS insurance_policies (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    issuing_institution_id INTEGER NOT NULL,
    listing_id UUID NOT NULL,
    order_item_id UUID NOT NULL UNIQUE,
    policyholder_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    insured_subject_type SMALLINT NOT NULL DEFAULT 0,
    insured_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    insured_fixed_asset_id UUID REFERENCES fixed_assets(id) ON DELETE RESTRICT,
    insured_order_item_id UUID REFERENCES order_items(id) ON DELETE RESTRICT,
    insured_institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    policy_number VARCHAR(50) NOT NULL,
    sum_insured_amount DECIMAL(18, 8) NOT NULL CHECK (sum_insured_amount > 0),
    premium_amount DECIMAL(18, 8) NOT NULL CHECK (premium_amount > 0),
    premium_currency SMALLINT NOT NULL,
    billing_cycle SMALLINT NOT NULL DEFAULT 0,
    payment_wallet_id UUID,
    payment_wallet_type SMALLINT NOT NULL,
    auto_pay BOOLEAN NOT NULL DEFAULT false,
    coverage_start_at TIMESTAMP WITH TIME ZONE NOT NULL,
    coverage_end_at TIMESTAMP WITH TIME ZONE NOT NULL,
    insurance_policy_status SMALLINT NOT NULL DEFAULT 0,
    cancelled_at TIMESTAMP WITH TIME ZONE,
    cancellation_reason TEXT,
    refund_amount DECIMAL(18, 8) CHECK (refund_amount IS NULL OR refund_amount >= 0),
    refund_transaction_id UUID,
    refund_transaction_created_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_ip_issuer_number UNIQUE (issuing_institution_id, policy_number),
    CONSTRAINT uq_ip_id_issuer UNIQUE (id, issuing_institution_id),
    CONSTRAINT fk_ip_listing FOREIGN KEY (listing_id, issuing_institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_ip_product FOREIGN KEY (listing_id, insured_subject_type)
        REFERENCES insurance_product_details (listing_id, insured_subject_type) ON DELETE RESTRICT,
    CONSTRAINT fk_ip_item FOREIGN KEY (order_item_id, listing_id)
        REFERENCES order_items (id, listing_id) ON DELETE RESTRICT,
    CONSTRAINT fk_ip_wallet FOREIGN KEY (payment_wallet_id, payment_wallet_type, premium_currency)
        REFERENCES wallets (id, wallet_type, currency) ON DELETE RESTRICT,
    CONSTRAINT fk_ip_refund_tx FOREIGN KEY (refund_transaction_id, refund_transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT chk_ip_refund_pair CHECK ((refund_transaction_id IS NULL) = (refund_transaction_created_at IS NULL)),
    CONSTRAINT chk_ip_refund_needs_cancel CHECK (refund_amount IS NULL OR cancelled_at IS NOT NULL),
    CONSTRAINT chk_ip_autopay CHECK (auto_pay = false OR payment_wallet_id IS NOT NULL),
    CONSTRAINT chk_policy_dates CHECK (coverage_end_at > coverage_start_at),
    CONSTRAINT chk_ip_subject CHECK (
        (insured_subject_type = 0 AND insured_fixed_asset_id IS NULL AND insured_order_item_id IS NULL AND insured_institution_id IS NULL) OR
        (insured_subject_type = 1 AND insured_fixed_asset_id IS NOT NULL AND insured_user_id IS NULL AND insured_order_item_id IS NULL AND insured_institution_id IS NULL) OR
        (insured_subject_type = 2 AND insured_order_item_id IS NOT NULL AND insured_user_id IS NULL AND insured_fixed_asset_id IS NULL AND insured_institution_id IS NULL) OR
        (insured_subject_type = 3 AND insured_institution_id IS NOT NULL AND insured_user_id IS NULL AND insured_fixed_asset_id IS NULL AND insured_order_item_id IS NULL) ) );
CREATE INDEX IF NOT EXISTS idx_policies_policyholder ON insurance_policies(policyholder_user_id);
CREATE INDEX IF NOT EXISTS idx_policies_insured_user ON insurance_policies(insured_user_id) WHERE insured_user_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_policies_issuer ON insurance_policies(issuing_institution_id, insurance_policy_status);
CREATE INDEX IF NOT EXISTS idx_policies_asset ON insurance_policies(insured_fixed_asset_id) WHERE insured_fixed_asset_id IS NOT NULL;

-- Police lehtarlari
CREATE TABLE IF NOT EXISTS insurance_policy_beneficiaries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    policy_id UUID NOT NULL REFERENCES insurance_policies(id) ON DELETE RESTRICT,
    beneficiary_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    share_percentage NUMERIC(9, 8) NOT NULL CHECK (share_percentage > 0 AND share_percentage <= 1),
    relationship_type SMALLINT NOT NULL DEFAULT 0,
    designation_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE UNIQUE INDEX IF NOT EXISTS uq_ipb_active ON insurance_policy_beneficiaries(policy_id, beneficiary_user_id) WHERE is_active;

-- Prim odeme bilgileri
CREATE TABLE IF NOT EXISTS insurance_premium_payments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    policy_id UUID NOT NULL,
    amount DECIMAL(18, 8) NOT NULL CHECK (amount > 0),
    tax_amount DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (tax_amount >= 0),
    currency SMALLINT NOT NULL,
    due_date DATE NOT NULL,
    attempt_count SMALLINT NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
    paid_at TIMESTAMP WITH TIME ZONE,
    transaction_id UUID,
    transaction_created_at TIMESTAMP WITH TIME ZONE,
    journal_entry_id UUID,
    insurance_premium_payment_status SMALLINT NOT NULL DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_ipp_policy FOREIGN KEY (policy_id, institution_id)
        REFERENCES insurance_policies (id, issuing_institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_premium_transaction FOREIGN KEY (transaction_id, transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT fk_ipp_journal FOREIGN KEY (journal_entry_id, institution_id)
        REFERENCES journal_entries (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_ipp_tx_pair CHECK ((transaction_id IS NULL) = (transaction_created_at IS NULL)),
    CONSTRAINT chk_ipp_paid CHECK (insurance_premium_payment_status <> 1 OR (paid_at IS NOT NULL AND transaction_id IS NOT NULL)),
    CONSTRAINT uq_ipp_policy_due UNIQUE (policy_id, due_date) );
CREATE INDEX IF NOT EXISTS idx_premium_payments_status
    ON insurance_premium_payments(insurance_premium_payment_status) WHERE insurance_premium_payment_status IN (0, 2);

-- Hasar kayitlari
CREATE TABLE IF NOT EXISTS insurance_claims (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    policy_id UUID NOT NULL,
    claimant_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    claim_number VARCHAR(50) NOT NULL,
    incident_date DATE NOT NULL,
    reported_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP,
    claimed_amount DECIMAL(18, 8) NOT NULL CHECK (claimed_amount > 0),
    approved_amount DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (approved_amount >= 0),
    currency SMALLINT NOT NULL,
    description TEXT NOT NULL,
    related_order_item_id UUID REFERENCES order_items(id) ON DELETE RESTRICT,
    insurance_claim_status SMALLINT NOT NULL DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_ic_policy FOREIGN KEY (policy_id, institution_id)
        REFERENCES insurance_policies (id, issuing_institution_id) ON DELETE RESTRICT,
    CONSTRAINT uq_ic_institution_number UNIQUE (institution_id, claim_number),
    CONSTRAINT uq_ic_id_institution UNIQUE (id, institution_id),
    CONSTRAINT chk_claim_approved_lte_claimed CHECK (approved_amount <= claimed_amount) );
CREATE INDEX IF NOT EXISTS idx_claims_policy ON insurance_claims(policy_id);
CREATE INDEX IF NOT EXISTS idx_claims_claimant ON insurance_claims(claimant_user_id);
CREATE INDEX IF NOT EXISTS idx_claims_status ON insurance_claims(institution_id, insurance_claim_status);

-- Hasar kanitlari
CREATE TABLE IF NOT EXISTS insurance_claim_evidence (
    claim_id UUID NOT NULL REFERENCES insurance_claims(id) ON DELETE RESTRICT,
    media_asset_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    evidence_type SMALLINT NOT NULL DEFAULT 0,
    is_sensitive BOOLEAN NOT NULL DEFAULT false,
    uploaded_by_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    uploaded_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (claim_id, media_asset_id) );

-- Hasar karar gecmisi
CREATE TABLE IF NOT EXISTS insurance_claim_adjudications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    claim_id UUID NOT NULL,
    reviewed_by_worker_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    decision SMALLINT NOT NULL DEFAULT 0,
    decided_amount DECIMAL(18, 8) CHECK (decided_amount IS NULL OR decided_amount >= 0),
    rejection_reason TEXT,
    notes TEXT,
    decided_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_ica_claim FOREIGN KEY (claim_id, institution_id)
        REFERENCES insurance_claims (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_ica_amount CHECK (decision NOT IN (1, 2) OR decided_amount IS NOT NULL),
    CONSTRAINT chk_ica_rejection CHECK (decision <> 3 OR rejection_reason IS NOT NULL) );
CREATE INDEX IF NOT EXISTS idx_adjudications_claim ON insurance_claim_adjudications(claim_id, decided_at DESC);

-- Tazminat odemeleri
CREATE TABLE IF NOT EXISTS insurance_claim_payouts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    claim_id UUID NOT NULL,
    payee_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    payout_amount DECIMAL(18, 8) NOT NULL CHECK (payout_amount > 0),
    currency SMALLINT NOT NULL,
    transaction_id UUID,
    transaction_created_at TIMESTAMP WITH TIME ZONE,
    journal_entry_id UUID,
    issued_by_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    approved_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    insurance_claim_payout_status SMALLINT NOT NULL DEFAULT 0,
    paid_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_icp_claim FOREIGN KEY (claim_id, institution_id)
        REFERENCES insurance_claims (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_icp_transaction FOREIGN KEY (transaction_id, transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT fk_icp_journal FOREIGN KEY (journal_entry_id, institution_id)
        REFERENCES journal_entries (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_icp_tx_pair CHECK ((transaction_id IS NULL) = (transaction_created_at IS NULL)),
    CONSTRAINT chk_icp_paid CHECK (insurance_claim_payout_status <> 1 OR (transaction_id IS NOT NULL AND paid_at IS NOT NULL)),
    CONSTRAINT chk_icp_two_people CHECK (approved_by_user_id IS NULL OR approved_by_user_id <> issued_by_user_id) );
CREATE INDEX IF NOT EXISTS idx_claim_payouts_claim ON insurance_claim_payouts(claim_id);

COMMIT;