-- ============================================================================
-- 028_pos_cash.sql
-- POS oturumları, kasa nakit hareketleri, nakit çıkış talepleri ve fişleri,
-- finansal talepler.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Sube bazli kasa oturumlari
CREATE TABLE IF NOT EXISTS pos_sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    branch_id UUID NOT NULL,
    opened_by_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    closed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    currency SMALLINT NOT NULL,
    opening_cash_amount DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (opening_cash_amount >= 0),
    expected_closing_cash_amount DECIMAL(18, 8),
    closing_cash_amount DECIMAL(18, 8) CHECK (closing_cash_amount IS NULL OR closing_cash_amount >= 0),
    cash_difference DECIMAL(18, 8) GENERATED ALWAYS AS (closing_cash_amount - expected_closing_cash_amount) STORED,
    pos_session_status SMALLINT NOT NULL DEFAULT 0,
    opened_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    closed_at TIMESTAMP WITH TIME ZONE,
    CONSTRAINT uq_pos_id_institution UNIQUE (id, institution_id),
    CONSTRAINT fk_pos_branch FOREIGN KEY (branch_id, institution_id)
        REFERENCES institution_branches (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_pos_close CHECK (closed_at IS NULL OR (closing_cash_amount IS NOT NULL AND closed_by_user_id IS NOT NULL)) );
CREATE UNIQUE INDEX IF NOT EXISTS uq_pos_open_per_worker
    ON pos_sessions(branch_id, opened_by_user_id, currency) WHERE pos_session_status = 0;
CREATE INDEX IF NOT EXISTS idx_pos_sessions_branch ON pos_sessions(branch_id, pos_session_status);

-- Kasa nakit hareketleri
CREATE TABLE IF NOT EXISTS pos_cash_movements (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    pos_session_id UUID NOT NULL,
    movement_type SMALLINT NOT NULL DEFAULT 0,
    amount DECIMAL(18, 8) NOT NULL CHECK (amount <> 0),
    currency SMALLINT NOT NULL,
    reference_type SMALLINT,
    reference_id UUID,
    performed_by_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_pcm_session FOREIGN KEY (pos_session_id, institution_id)
        REFERENCES pos_sessions (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_pcm_reference_pair CHECK ((reference_type IS NULL) = (reference_id IS NULL)) );
CREATE INDEX IF NOT EXISTS idx_pcm_session ON pos_cash_movements(pos_session_id);

-- Finansal talepler
CREATE TABLE IF NOT EXISTS financial_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id INTEGER NOT NULL REFERENCES users(id),
    request_type SMALLINT NOT NULL,
    request_details JSONB NOT NULL,
    financial_request_status SMALLINT NOT NULL DEFAULT 0,
    processed_by_user_id INTEGER REFERENCES users(id),
    reviewer_comment TEXT,
    processed_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );

-- Para cikisi icin dogrulama kodu ve islemler
CREATE TABLE IF NOT EXISTS withdrawal_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    wallet_id UUID NOT NULL,
    amount DECIMAL(18, 8) NOT NULL CHECK (amount > 0),
    fee_deducted DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (fee_deducted >= 0),
    wallet_type SMALLINT NOT NULL,
    currency SMALLINT NOT NULL,
    verification_code_hash VARCHAR(64),
    failed_attempts SMALLINT NOT NULL DEFAULT 0,
    is_verified BOOLEAN NOT NULL DEFAULT false,
    withdrawal_status SMALLINT NOT NULL DEFAULT 0,
    assigned_institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    assigned_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    qr_data TEXT,
    wallet_hold_id UUID REFERENCES wallet_holds(id) ON DELETE RESTRICT,
    transaction_id UUID,
    transaction_created_at TIMESTAMP WITH TIME ZONE,
    verified_at TIMESTAMP WITH TIME ZONE,
    paid_declared_at TIMESTAMP WITH TIME ZONE,
    user_confirmed_at TIMESTAMP WITH TIME ZONE,
    expires_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT (CURRENT_TIMESTAMP + INTERVAL '15 minutes'),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    completed_at TIMESTAMP WITH TIME ZONE,
    CONSTRAINT fk_wr_wallet FOREIGN KEY (wallet_id, wallet_type, currency) REFERENCES wallets (id, wallet_type, currency) ON DELETE RESTRICT,
    CONSTRAINT fk_wr_transaction FOREIGN KEY (transaction_id, transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT chk_wr_tx_pair CHECK ((transaction_id IS NULL) = (transaction_created_at IS NULL)),
    CONSTRAINT chk_wr_fee CHECK (fee_deducted < amount),
    CONSTRAINT chk_wr_agent CHECK (assigned_user_id IS NULL OR assigned_institution_id IS NOT NULL) );
CREATE INDEX IF NOT EXISTS idx_wr_user ON withdrawal_requests(user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_wr_agent ON withdrawal_requests(assigned_institution_id, withdrawal_status);
CREATE UNIQUE INDEX IF NOT EXISTS uq_wr_open_per_wallet
    ON withdrawal_requests(user_id, wallet_id) WHERE withdrawal_status IN (0, 1, 2, 3, 4);

-- Cikis fisi makbuzlari
CREATE TABLE IF NOT EXISTS cash_outflow_slips (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    slip_number VARCHAR(50) NOT NULL,
    withdrawal_request_id UUID REFERENCES withdrawal_requests(id) ON DELETE RESTRICT,
    real_world_account_id INTEGER NOT NULL,
    source_chart_account_id INTEGER NOT NULL,
    amount DECIMAL(18, 8) NOT NULL CHECK (amount > 0),
    fee_deducted DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (fee_deducted >= 0),
    net_paid_amount DECIMAL(18, 8) NOT NULL CHECK (net_paid_amount > 0),
    currency SMALLINT NOT NULL,
    issued_by_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    recipient_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    journal_entry_id UUID,
    cash_outflow_slip_status SMALLINT NOT NULL DEFAULT 0,
    cash_outflow_slip_notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_cos_institution_number UNIQUE (institution_id, slip_number),
    CONSTRAINT fk_cos_rwa FOREIGN KEY (real_world_account_id, institution_id)
        REFERENCES real_world_accounts (id, owner_institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_cos_account FOREIGN KEY (source_chart_account_id, institution_id)
        REFERENCES chart_of_accounts (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_cos_journal FOREIGN KEY (journal_entry_id, institution_id)
        REFERENCES journal_entries (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_cos_net CHECK (net_paid_amount = amount - fee_deducted) );
CREATE UNIQUE INDEX IF NOT EXISTS uq_cash_outflow_per_request
    ON cash_outflow_slips (withdrawal_request_id)
    WHERE withdrawal_request_id IS NOT NULL AND cash_outflow_slip_status <> 2;

COMMIT;