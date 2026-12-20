-- ============================================================================
-- 013_jurisdiction_disputes.sql
-- Hakemlik kuralları, uyuşmazlık süreci, taraflar, olaylar, hakemler, kararlar,
-- çıkış hesaplaşma satırları, çıkışta cüzdan boşaltma.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Hakemlik rollerini ulke bazli tutar
CREATE TABLE IF NOT EXISTS jurisdiction_rules (
    id SERIAL PRIMARY KEY,
    country_code SMALLINT NOT NULL,
    state_or_region SMALLINT,
    rule_code SMALLINT NOT NULL REFERENCES jurisdiction_rule_types(rule_code),
    termination_type SMALLINT,
    position_type SMALLINT,
    parameters JSONB NOT NULL CHECK (jsonb_typeof(parameters) = 'object'),
    legal_reference TEXT,
    legal_document_media_asset_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    effective_from DATE NOT NULL,
    effective_until DATE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_jr_effective_dates CHECK (effective_until IS NULL OR effective_until >= effective_from) );
CREATE INDEX IF NOT EXISTS idx_jr_lookup ON jurisdiction_rules(country_code, rule_code, is_active, effective_from);

-- Sirket ici veya Sirketler arasi anlasmazlik durumlari
CREATE TABLE IF NOT EXISTS disputes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    subject_type SMALLINT NOT NULL,
    subject_id UUID NOT NULL,
    governing_country_code SMALLINT NOT NULL,
    governing_region SMALLINT,
    process_rule_id INTEGER REFERENCES jurisdiction_rules(id) ON DELETE RESTRICT,
    forum_type SMALLINT NOT NULL,
    dispute_status SMALLINT NOT NULL DEFAULT 0,
    claimed_amount DECIMAL(18, 8) CHECK (claimed_amount >= 0),
    currency SMALLINT,
    description TEXT NOT NULL,
    filed_by_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    filed_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP,
    response_due_at TIMESTAMP WITH TIME ZONE,
    decision_due_at TIMESTAMP WITH TIME ZONE,
    decided_at TIMESTAMP WITH TIME ZONE,
    closed_at TIMESTAMP WITH TIME ZONE,
    escrow_id UUID,
    escrow_created_at TIMESTAMP WITH TIME ZONE,
    CONSTRAINT chk_dispute_amount_currency CHECK ((claimed_amount IS NULL) = (currency IS NULL)),
    CONSTRAINT fk_dispute_escrow FOREIGN KEY (escrow_id, escrow_created_at)
        REFERENCES escrow_records (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT chk_dispute_escrow_pair CHECK ((escrow_id IS NULL) = (escrow_created_at IS NULL)) );
CREATE INDEX IF NOT EXISTS idx_disputes_subject ON disputes(subject_type, subject_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_disputes_open ON disputes(subject_type, subject_id) WHERE dispute_status < 5;

-- Tum suraclerde davaci davali dava kayitlari
CREATE TABLE IF NOT EXISTS dispute_parties (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    dispute_id UUID NOT NULL REFERENCES disputes(id) ON DELETE RESTRICT,
    party_role SMALLINT NOT NULL,
    user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    CONSTRAINT chk_dp_party CHECK (num_nonnulls(user_id, institution_id) = 1) );
CREATE INDEX IF NOT EXISTS idx_dp_dispute ON dispute_parties(dispute_id);

-- Süreç günlüğü (değiştirilmez, sadece eklenir)
CREATE TABLE IF NOT EXISTS dispute_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    dispute_id UUID NOT NULL REFERENCES disputes(id) ON DELETE RESTRICT,
    event_type SMALLINT NOT NULL,
    actor_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    note TEXT,
    media_asset_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    occurred_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_de_dispute ON dispute_events(dispute_id, occurred_at);

CREATE TABLE IF NOT EXISTS dispute_arbitrators (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    dispute_id UUID NOT NULL REFERENCES disputes(id) ON DELETE RESTRICT,
    arbitrator_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    panel_role SMALLINT NOT NULL DEFAULT 0,
    appointed_by SMALLINT NOT NULL,
    conflict_checked_at TIMESTAMP WITH TIME ZONE,
    accepted_at TIMESTAMP WITH TIME ZONE,
    recused_at TIMESTAMP WITH TIME ZONE,
    recusal_reason TEXT,
    CONSTRAINT unq_dispute_arbitrator UNIQUE (dispute_id, arbitrator_user_id) );

CREATE TABLE IF NOT EXISTS dispute_awards (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    dispute_id UUID NOT NULL REFERENCES disputes(id) ON DELETE RESTRICT,
    approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    decided_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    outcome SMALLINT NOT NULL,
    awarded_amount DECIMAL(18, 8) CHECK (awarded_amount >= 0),
    currency SMALLINT,
    reasoning TEXT NOT NULL,
    award_media_asset_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    appeal_deadline_at TIMESTAMP WITH TIME ZONE,
    is_final BOOLEAN NOT NULL DEFAULT FALSE,
    decided_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_award_decider CHECK (num_nonnulls(approval_id, decided_by_user_id) = 1) );
CREATE INDEX IF NOT EXISTS idx_awards_dispute ON dispute_awards(dispute_id);

-- Isden ayrilma surecinin kaydi
CREATE TABLE IF NOT EXISTS institution_exit_settlement_lines (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    settlement_id UUID NOT NULL REFERENCES institution_exit_settlements(id) ON DELETE RESTRICT,
    line_type SMALLINT NOT NULL,
    amount DECIMAL(18, 8) NOT NULL CHECK (amount <> 0),
    currency SMALLINT NOT NULL,
    jurisdiction_rule_id INTEGER REFERENCES jurisdiction_rules(id) ON DELETE RESTRICT,
    tax_rule_id INTEGER REFERENCES tax_rates_and_rules(id) ON DELETE RESTRICT,
    dispute_award_id UUID REFERENCES dispute_awards(id) ON DELETE RESTRICT,
    transaction_id UUID,
    transaction_created_at TIMESTAMP WITH TIME ZONE,
    CONSTRAINT fk_iesl_transaction FOREIGN KEY (transaction_id, transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT chk_iesl_tx_pair CHECK ((transaction_id IS NULL) = (transaction_created_at IS NULL)),
    CONSTRAINT chk_iesl_tax CHECK (line_type <> 2 OR (tax_rule_id IS NOT NULL AND amount < 0)),
    position_id INTEGER REFERENCES worker_institution_positions(id) ON DELETE RESTRICT,
    contribution_id UUID REFERENCES institution_capital_contributions(id) ON DELETE RESTRICT,
    fixed_asset_id UUID REFERENCES fixed_assets(id) ON DELETE RESTRICT,
    valuation_id UUID REFERENCES fixed_asset_valuations(id) ON DELETE RESTRICT,
    supporting_media_asset_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    CONSTRAINT fk_iesl_valuation_asset FOREIGN KEY (valuation_id, fixed_asset_id)
         REFERENCES fixed_asset_valuations (id, fixed_asset_id) ON DELETE RESTRICT,
    due_date DATE,
    settled_at TIMESTAMP WITH TIME ZONE,
    description TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_iesl_currency FOREIGN KEY (settlement_id, currency)
         REFERENCES institution_exit_settlements (id, currency) ON DELETE RESTRICT,
    CONSTRAINT chk_iesl_asset_return CHECK (
        line_type <> 6 OR (fixed_asset_id IS NOT NULL AND valuation_id IS NOT NULL AND contribution_id IS NOT NULL)),
    CONSTRAINT chk_iesl_adjustment_note CHECK (line_type <> 7 OR description IS NOT NULL) );
CREATE INDEX IF NOT EXISTS idx_iesl_settlement ON institution_exit_settlement_lines(settlement_id);
CREATE INDEX IF NOT EXISTS idx_iesl_unsettled ON institution_exit_settlement_lines(due_date) WHERE settled_at IS NULL;

-- Isden ayrilma surecinde cuzdan sifirlama islemleri
CREATE TABLE IF NOT EXISTS institution_exit_wallet_sweeps (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    settlement_id UUID NOT NULL REFERENCES institution_exit_settlements(id) ON DELETE RESTRICT,
    source_wallet_id UUID NOT NULL REFERENCES wallets(id) ON DELETE RESTRICT,
    source_wallet_type SMALLINT NOT NULL,
    destination_wallet_id UUID NOT NULL REFERENCES wallets(id) ON DELETE RESTRICT,
    destination_wallet_type SMALLINT NOT NULL,
    currency SMALLINT NOT NULL,
    swept_amount DECIMAL(18, 8) NOT NULL CHECK (swept_amount > 0),
    sweep_status SMALLINT NOT NULL DEFAULT 0,
    transaction_id UUID,
    transaction_created_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    reviewed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    reviewed_at TIMESTAMP WITH TIME ZONE,
    completed_at TIMESTAMP WITH TIME ZONE,
    adjustment_amount DECIMAL(18, 8) NOT NULL DEFAULT 0.00,
    adjustment_transaction_id UUID,
    adjustment_transaction_created_at TIMESTAMP WITH TIME ZONE,
    settlement_notes TEXT,
    CONSTRAINT fk_iews_adjustment_tx FOREIGN KEY (adjustment_transaction_id, adjustment_transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT chk_iews_adj_pair CHECK ((adjustment_transaction_id IS NULL) = (adjustment_transaction_created_at IS NULL)),
    CONSTRAINT chk_iews_adj_tx CHECK ((adjustment_amount = 0) = (adjustment_transaction_id IS NULL)),
    CONSTRAINT chk_iews_review CHECK ((reviewed_at IS NULL) = (reviewed_by_user_id IS NULL)),
    CONSTRAINT fk_iews_transaction FOREIGN KEY (transaction_id, transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT fk_iews_source_currency FOREIGN KEY (source_wallet_id, source_wallet_type, currency)
         REFERENCES wallets (id, wallet_type, currency) ON DELETE RESTRICT,
    CONSTRAINT fk_iews_destinaton_currency FOREIGN KEY (destination_wallet_id, destination_wallet_type, currency)
         REFERENCES wallets (id, wallet_type, currency) ON DELETE RESTRICT,
    CONSTRAINT chk_iews_tx_pair CHECK ((transaction_id IS NULL) = (transaction_created_at IS NULL)),
    CONSTRAINT chk_iews_wallets CHECK (source_wallet_id <> destination_wallet_id),
    CONSTRAINT unq_iews_source UNIQUE (settlement_id, source_wallet_id) );

COMMIT;