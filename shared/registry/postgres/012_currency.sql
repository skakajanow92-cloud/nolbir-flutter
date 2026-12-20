-- ============================================================================
-- 012_currency.sql
-- Döviz kurları ve cüzdanlar arası kur dönüşümü.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Doviz ceviri arbitraj bilgilerini tutar
CREATE TABLE IF NOT EXISTS currency_exchange_rates (
    id BIGSERIAL PRIMARY KEY,
    source_id INTEGER NOT NULL REFERENCES exchange_rate_sources(id) ON DELETE RESTRICT,
    base_currency SMALLINT NOT NULL,
    target_currency SMALLINT NOT NULL,
    buy_rate NUMERIC(18, 8) NOT NULL CHECK (buy_rate > 0),
    sell_rate NUMERIC(18, 8) NOT NULL CHECK (sell_rate > 0),
    metadata JSONB DEFAULT '{}'::jsonb,
    fetched_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_cer_pair CHECK (base_currency <> target_currency),
    CONSTRAINT chk_cer_spread CHECK (sell_rate >= buy_rate),
    CONSTRAINT unq_currency_pair_time UNIQUE (source_id, base_currency, target_currency, fetched_at) );
CREATE INDEX IF NOT EXISTS idx_exchange_rates_lookup
    ON currency_exchange_rates (base_currency, target_currency, fetched_at DESC);

-- Cuzdanlar arasi kur donusumu: teklif + gerceklesen islem
CREATE TABLE IF NOT EXISTS currency_conversions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    from_wallet_type SMALLINT NOT NULL,
    to_wallet_type SMALLINT NOT NULL,
    from_wallet_id UUID NOT NULL,
    to_wallet_id UUID NOT NULL,
    from_currency SMALLINT NOT NULL,
    to_currency SMALLINT NOT NULL,
    from_amount DECIMAL(18, 8) NOT NULL CHECK (from_amount > 0),
    to_amount DECIMAL(18, 8) NOT NULL CHECK (to_amount > 0),
    applied_rate NUMERIC(18, 8) NOT NULL CHECK (applied_rate > 0),
    rate_id BIGINT NOT NULL REFERENCES currency_exchange_rates(id) ON DELETE RESTRICT,
    cross_rate_id BIGINT REFERENCES currency_exchange_rates(id) ON DELETE RESTRICT,
    fee_amount DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (fee_amount >= 0),
    conversion_reason SMALLINT NOT NULL DEFAULT 0,
    conversion_status SMALLINT NOT NULL DEFAULT 0,
    quote_expires_at TIMESTAMP WITH TIME ZONE NOT NULL,
    debit_transaction_id UUID,
    debit_transaction_created_at TIMESTAMP WITH TIME ZONE,
    credit_transaction_id UUID,
    credit_transaction_created_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    completed_at TIMESTAMP WITH TIME ZONE,
    CONSTRAINT fk_cc_from_wallet FOREIGN KEY (from_wallet_id, from_wallet_type, from_currency)
        REFERENCES wallets (id, wallet_type, currency) ON DELETE RESTRICT,
    CONSTRAINT fk_cc_to_wallet FOREIGN KEY (to_wallet_id, to_wallet_type, to_currency)
        REFERENCES wallets (id, wallet_type, currency) ON DELETE RESTRICT,
    CONSTRAINT fk_cc_debit_tx FOREIGN KEY (debit_transaction_id, debit_transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT fk_cc_credit_tx FOREIGN KEY (credit_transaction_id, credit_transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT chk_cc_currencies CHECK (from_currency <> to_currency),
    CONSTRAINT chk_cc_debit_pair CHECK ((debit_transaction_id IS NULL) = (debit_transaction_created_at IS NULL)),
    CONSTRAINT chk_cc_credit_pair CHECK ((credit_transaction_id IS NULL) = (credit_transaction_created_at IS NULL)),
    CONSTRAINT chk_cc_completed CHECK (conversion_status <> 1 OR (debit_transaction_id IS NOT NULL AND credit_transaction_id IS NOT NULL)) );
CREATE INDEX IF NOT EXISTS idx_cc_user ON currency_conversions(user_id, created_at DESC);

COMMIT;