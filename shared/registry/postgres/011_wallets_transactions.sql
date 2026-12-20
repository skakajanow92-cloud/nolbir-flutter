-- ============================================================================
-- 011_wallets_transactions.sql
-- Cüzdanlar, hold'lar, işlemler (partitioned), escrow, işlem komisyonları,
-- komisyon kuralları, sistem komisyonları, işlem itiraz/iade.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Kullanici Calisan ve Kurum cuzdanlarini tutar
CREATE TABLE IF NOT EXISTS wallets (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    wallet_type SMALLINT NOT NULL,
    user_id INTEGER REFERENCES users(id),
    institution_id INTEGER REFERENCES institutions(id),
    wallet_number VARCHAR(100) UNIQUE NOT NULL,
    currency SMALLINT NOT NULL DEFAULT 0,
    balance DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (balance >= 0),
    wallet_status SMALLINT NOT NULL DEFAULT 0,
    eligibility_document_id UUID REFERENCES user_country_documents(id) ON DELETE RESTRICT,
    closure_reason SMALLINT,
    closure_scheduled_at TIMESTAMP WITH TIME ZONE,
    closed_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_wallet_id_currency UNIQUE (id, wallet_type, currency),
    CONSTRAINT chk_wallet_owner CHECK (
        (wallet_type IN (0,2) AND user_id IS NOT NULL AND institution_id IS NULL) OR
        (wallet_type = 1 AND institution_id IS NOT NULL AND user_id IS NULL) ),
    CONSTRAINT chk_wallet_eligibility_user_only CHECK (eligibility_document_id IS NULL OR wallet_type = 0),
    CONSTRAINT chk_wallet_closed_empty CHECK (wallet_status <> 2 OR (balance = 0 AND closed_at IS NOT NULL)) );
CREATE UNIQUE INDEX IF NOT EXISTS idx_unique_user_currency
   ON wallets (user_id, wallet_type, currency) WHERE user_id IS NOT NULL AND wallet_status <> 2;
CREATE UNIQUE INDEX IF NOT EXISTS idx_unique_institution_currency
   ON wallets (institution_id, currency) WHERE institution_id IS NOT NULL AND wallet_status <> 2;

-- Cüzdanlarda anlık ön bloke (Hold / Rezervasyon) tutarını tutar
CREATE TABLE IF NOT EXISTS wallet_holds (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    wallet_id UUID NOT NULL REFERENCES wallets(id) ON DELETE RESTRICT,
    initiated_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    amount DECIMAL(18,8) NOT NULL CHECK (amount > 0),
    currency SMALLINT NOT NULL DEFAULT 0,
    purpose SMALLINT NOT NULL,
    reference_type SMALLINT NOT NULL,
    reference_id UUID NOT NULL,
    wallet_hold_status SMALLINT NOT NULL DEFAULT 0,
    metadata JSONB,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    expires_at TIMESTAMP WITH TIME ZONE,
    resolved_at TIMESTAMP WITH TIME ZONE  );
CREATE INDEX IF NOT EXISTS idx_wallet_holds_wallet ON wallet_holds(wallet_id, wallet_hold_status);
CREATE INDEX IF NOT EXISTS idx_wallet_holds_reference ON wallet_holds(reference_type, reference_id);
CREATE INDEX IF NOT EXISTS idx_wallet_holds_status ON wallet_holds(wallet_hold_status);
CREATE INDEX IF NOT EXISTS idx_wallet_holds_metadata_gin ON wallet_holds USING gin (metadata);
COMMENT ON TABLE wallet_holds IS
 'Cüzdanlarda anlık sipariş, teklif veya rezervasyon amaçlı geçici bakiye blokajları.';

-- Finansal islem kaydinini tutar (partitioned)
CREATE TABLE IF NOT EXISTS transactions (
    id UUID DEFAULT gen_random_uuid(),
    trace_id UUID NOT NULL DEFAULT gen_random_uuid(),
    sender_wallet_id UUID REFERENCES wallets(id) ON DELETE RESTRICT,
    sender_wallet_type SMALLINT,
    receiver_wallet_id UUID REFERENCES wallets(id) ON DELETE RESTRICT,
    receiver_wallet_type SMALLINT,
    initiated_by_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    amount NUMERIC(18, 8) NOT NULL CHECK (amount > 0),
    fee_amount NUMERIC(18, 8) NOT NULL DEFAULT 0.0000 CHECK (fee_amount >= 0),
    currency SMALLINT NOT NULL DEFAULT 0,
    tx_type SMALLINT NOT NULL,
    transaction_status SMALLINT NOT NULL DEFAULT 0,
    transaction_metadata JSONB,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_transactions PRIMARY KEY (id, created_at),
    CONSTRAINT uk_transactions_trace_id UNIQUE (trace_id, created_at),
    CONSTRAINT uk_transactions_currency UNIQUE (id, created_at, currency),
    CONSTRAINT chk_transaction_nonnulls CHECK (num_nonnulls(sender_wallet_id, receiver_wallet_id) >= 1),
    CONSTRAINT chk_tx_different_wallets CHECK (sender_wallet_id IS DISTINCT FROM receiver_wallet_id),
    CONSTRAINT fk_sender_wallet_id_currency FOREIGN KEY (sender_wallet_id, sender_wallet_type, currency) REFERENCES wallets (id, wallet_type, currency),
    CONSTRAINT fk_receiver_wallet_id_currency FOREIGN KEY (receiver_wallet_id, receiver_wallet_type, currency) REFERENCES wallets (id, wallet_type, currency)
     ) PARTITION BY RANGE (created_at);
CREATE TABLE IF NOT EXISTS transactions_default PARTITION OF transactions DEFAULT;
CREATE TABLE IF NOT EXISTS transactions_2026 PARTITION OF transactions
    FOR VALUES FROM ('2026-01-01') TO ('2027-01-01');
CREATE TABLE IF NOT EXISTS transactions_2027 PARTITION OF transactions
    FOR VALUES FROM ('2027-01-01') TO ('2028-01-01');
CREATE INDEX IF NOT EXISTS idx_tx_sender ON transactions(sender_wallet_id, created_at);
CREATE INDEX IF NOT EXISTS idx_tx_receiver ON transactions(receiver_wallet_id, created_at);
CREATE INDEX IF NOT EXISTS idx_tx_user ON transactions(initiated_by_user_id, created_at);

-- Blokeli ortak güvence (Escrow / Emanet) hesaplarını tutar (partitioned)
CREATE TABLE IF NOT EXISTS escrow_records (
    id UUID DEFAULT gen_random_uuid(),
    transaction_id UUID NOT NULL,
    transaction_created_at TIMESTAMP WITH TIME ZONE NOT NULL,
    payer_wallet_id UUID NOT NULL REFERENCES wallets(id) ON DELETE RESTRICT,
    payee_wallet_id UUID NOT NULL REFERENCES wallets(id) ON DELETE RESTRICT,
    amount DECIMAL(18, 8) NOT NULL CHECK (amount >= 0),
    system_commission_amount DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (system_commission_amount >= 0),
    net_payee_amount DECIMAL(18, 8) NOT NULL CHECK (net_payee_amount >= 0),
    currency SMALLINT NOT NULL DEFAULT 0,
    escrow_status SMALLINT NOT NULL DEFAULT 0,
    metadata JSONB,
    expires_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_escrow_records PRIMARY KEY (id, created_at),
    CONSTRAINT fk_escrow_transaction FOREIGN KEY (transaction_id, transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT chk_escrow_different_wallets CHECK (
        payer_wallet_id IS DISTINCT FROM payee_wallet_id ) ) PARTITION BY RANGE (created_at);
CREATE TABLE IF NOT EXISTS escrow_records_default
    PARTITION OF escrow_records DEFAULT;
CREATE TABLE IF NOT EXISTS escrow_records_2026 PARTITION OF escrow_records
    FOR VALUES FROM ('2026-01-01') TO ('2027-01-01');
CREATE TABLE IF NOT EXISTS escrow_records_2027 PARTITION OF escrow_records
    FOR VALUES FROM ('2027-01-01') TO ('2028-01-01');
CREATE INDEX IF NOT EXISTS idx_escrow_payer ON escrow_records(payer_wallet_id);
CREATE INDEX IF NOT EXISTS idx_escrow_payee ON escrow_records(payee_wallet_id);
CREATE INDEX IF NOT EXISTS idx_escrow_status ON escrow_records(escrow_status);
CREATE INDEX IF NOT EXISTS idx_escrow_metadata_gin ON escrow_records USING gin (metadata);
COMMENT ON TABLE escrow_records IS
 'Güvenli ticaret ve veresiye işlemleri için fonların blokede tutulduğu emanet (Escrow) defteri.';

-- Komisyon kurallarini taraflarini tutar
CREATE TABLE IF NOT EXISTS commission_rules (
    id SERIAL PRIMARY KEY,
    category_code SMALLINT,
    actor_type SMALLINT NOT NULL,
    commission_type SMALLINT NOT NULL,
    commission_value DECIMAL(18, 8) NOT NULL CHECK (commission_value >= 0),
    min_commission_amount DECIMAL(18, 8) CHECK (min_commission_amount IS NULL OR min_commission_amount >= 0),
    max_commission_amount DECIMAL(18, 8) CHECK (max_commission_amount IS NULL OR max_commission_amount >= 0),
    currency SMALLINT,
    is_active BOOLEAN NOT NULL DEFAULT true,
    effective_from TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP,
    effective_until TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_cr_type_value CHECK (commission_type <> 0 OR commission_value <= 1),
    CONSTRAINT chk_cr_type_currency CHECK (commission_type <> 1 OR currency IS NOT NULL),
    CONSTRAINT chk_commission_dates CHECK (effective_until IS NULL OR effective_until > effective_from),
    CONSTRAINT chk_commission_min_max CHECK (max_commission_amount IS NULL OR min_commission_amount IS NULL OR max_commission_amount >= min_commission_amount) );
CREATE INDEX IF NOT EXISTS idx_commission_lookup ON commission_rules (category_code, actor_type, is_active);

-- Cok tarafli islem bazli kesilen komisyonlari tutar
CREATE TABLE IF NOT EXISTS transaction_commissions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    transaction_id UUID NOT NULL,
    transaction_created_at TIMESTAMP WITH TIME ZONE NOT NULL,
    commission_rule_id INTEGER REFERENCES commission_rules(id) ON DELETE RESTRICT,
    charged_actor_type SMALLINT NOT NULL,
    charged_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    charged_institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    amount DECIMAL(18, 8) NOT NULL CHECK (amount >= 0),
    currency SMALLINT NOT NULL,
    system_wallet_id UUID REFERENCES wallets(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_commission_charged_ref CHECK (
    (charged_actor_type IN (0,1) AND charged_user_id IS NOT NULL AND charged_institution_id IS NULL) OR
    (charged_actor_type = 2      AND charged_institution_id IS NOT NULL AND charged_user_id IS NULL) ),
    CONSTRAINT fk_txcommission_transaction FOREIGN KEY (transaction_id, transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT );
CREATE INDEX IF NOT EXISTS idx_txcommission_transaction ON transaction_commissions(transaction_id);

-- Sistemin uygulayacagi komisyon sinirlarini tutar
CREATE TABLE IF NOT EXISTS system_commissions (
    id SERIAL PRIMARY KEY,
    currency SMALLINT NOT NULL,
    user_type SMALLINT NOT NULL DEFAULT 0,
    tx_type SMALLINT NOT NULL DEFAULT 0,
    base_rate DECIMAL(5, 4) DEFAULT 0.002 CHECK (base_rate BETWEEN 0 AND 1),
    promo_rate DECIMAL(5, 4) CHECK (promo_rate BETWEEN 0 AND 1),
    promo_expiry TIMESTAMP WITH TIME ZONE,
    updated_by_user_id INTEGER REFERENCES users(id),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_sc_promo_rate_expiry CHECK ((promo_rate IS NULL) = (promo_expiry IS NULL)),
    CONSTRAINT unique_app_rate_per_type UNIQUE (currency, user_type, tx_type) );

-- Sistem içerisindeki finansal itiraz, anlaşmazlık ve iade işlemlerini tutar
CREATE TABLE IF NOT EXISTS transaction_disputes_and_refunds (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    transaction_id UUID NOT NULL,
    transaction_created_at TIMESTAMP WITH TIME ZONE NOT NULL,
    dispute_type SMALLINT NOT NULL DEFAULT 0,
    requested_by_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    claimed_amount NUMERIC(18, 8) NOT NULL CHECK (claimed_amount > 0),
    approved_amount NUMERIC(18, 8) NOT NULL DEFAULT 0.00 CHECK (approved_amount >= 0),
    currency SMALLINT NOT NULL,
    reason_code SMALLINT NOT NULL,
    reason_description TEXT,
    transaction_dispute_and_refund_status SMALLINT NOT NULL DEFAULT 0,
    evidence_media_ids UUID[] DEFAULT '{}',
    resolved_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    resolution_notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    resolved_at TIMESTAMP WITH TIME ZONE,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_approved_lte_claimed CHECK (approved_amount <= claimed_amount),
    CONSTRAINT chk_tdar_status CHECK (transaction_dispute_and_refund_status NOT IN (2,3)
         OR (resolved_at IS NOT NULL AND resolved_by_user_id IS NOT NULL)),
    CONSTRAINT fk_dispute_transaction FOREIGN KEY (transaction_id, transaction_created_at, currency)
        REFERENCES transactions (id, created_at, currency) ON DELETE RESTRICT );
CREATE INDEX IF NOT EXISTS idx_disputes_transaction ON transaction_disputes_and_refunds (transaction_id);
CREATE INDEX IF NOT EXISTS idx_disputes_user ON transaction_disputes_and_refunds (requested_by_user_id);
CREATE INDEX IF NOT EXISTS idx_disputes_status ON transaction_disputes_and_refunds (transaction_dispute_and_refund_status);
COMMENT ON TABLE transaction_disputes_and_refunds IS
 'Müşteri ve esnaf arasındaki ödeme itirazları, iade talepleri ve emanet çözüve bağlama defteri.';

COMMIT;