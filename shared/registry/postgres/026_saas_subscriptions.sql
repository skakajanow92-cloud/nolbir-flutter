-- ============================================================================
-- 026_saas_subscriptions.sql
-- SaaS lisans, abonelik, koltuk, hosting kaynak abonelikleri, abonelik
-- tahsilatları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Bulut hizmetlerinin detay bilgileri
CREATE TABLE IF NOT EXISTS saas_license_details (
    listing_id UUID PRIMARY KEY,
    institution_id INTEGER NOT NULL,
    license_model SMALLINT NOT NULL DEFAULT 0,
    billing_cycle SMALLINT,
    seat_limit INTEGER CHECK (seat_limit IS NULL OR seat_limit > 0),
    device_integration_required BOOLEAN NOT NULL DEFAULT false,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_sld_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT );

-- Bulut hizmetlerine abonelik bilgileri
CREATE TABLE IF NOT EXISTS saas_active_subscriptions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_item_id UUID NOT NULL UNIQUE,
    listing_id UUID NOT NULL REFERENCES saas_license_details(listing_id) ON DELETE RESTRICT,
    subscriber_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    subscriber_institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    payment_wallet_id UUID,
    payment_wallet_type SMALLINT NOT NULL,
    currency SMALLINT NOT NULL,
    auto_renew BOOLEAN NOT NULL DEFAULT false,
    started_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    current_period_end TIMESTAMP WITH TIME ZONE,
    cancelled_at TIMESTAMP WITH TIME ZONE,
    saas_active_subscription_status SMALLINT NOT NULL DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_sas_item FOREIGN KEY (order_item_id, listing_id)
        REFERENCES order_items (id, listing_id) ON DELETE RESTRICT,
    CONSTRAINT fk_sas_wallet FOREIGN KEY (payment_wallet_id, payment_wallet_type, currency)
        REFERENCES wallets (id, wallet_type, currency) ON DELETE RESTRICT,
    CONSTRAINT chk_saas_subscriber CHECK (num_nonnulls(subscriber_user_id, subscriber_institution_id) = 1),
    CONSTRAINT chk_saas_autorenew CHECK (auto_renew = false OR payment_wallet_id IS NOT NULL),
    CONSTRAINT chk_saas_cancelled CHECK (saas_active_subscription_status <> 2 OR cancelled_at IS NOT NULL) );
CREATE INDEX IF NOT EXISTS idx_saas_subs_period_end
    ON saas_active_subscriptions(current_period_end) WHERE saas_active_subscription_status = 0;
CREATE UNIQUE INDEX IF NOT EXISTS uq_saas_active
    ON saas_active_subscriptions (listing_id, (COALESCE(subscriber_user_id, -1)), (COALESCE(subscriber_institution_id, -1)))
    WHERE saas_active_subscription_status IN (0, 1);

-- Kurumsal aboneliklerde koltuk atamalari
CREATE TABLE IF NOT EXISTS saas_subscription_seats (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    subscription_id UUID NOT NULL REFERENCES saas_active_subscriptions(id) ON DELETE RESTRICT,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    assigned_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    revoked_at TIMESTAMP WITH TIME ZONE );
CREATE UNIQUE INDEX IF NOT EXISTS uq_sss_active_seat
    ON saas_subscription_seats(subscription_id, user_id) WHERE revoked_at IS NULL;

-- Olculebilir kaynak abonelikleri
CREATE TABLE IF NOT EXISTS hosting_resource_subscriptions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    order_item_id UUID NOT NULL UNIQUE,
    listing_id UUID NOT NULL,
    subscriber_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    subscriber_institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    resource_pool_id UUID NOT NULL,
    allocated_capacity DECIMAL(18, 8) NOT NULL CHECK (allocated_capacity > 0),
    unit_type SMALLINT NOT NULL DEFAULT 0,
    billing_cycle SMALLINT NOT NULL DEFAULT 0,
    payment_wallet_id UUID,
    payment_wallet_type SMALLINT NOT NULL,
    currency SMALLINT NOT NULL,
    auto_renew BOOLEAN NOT NULL DEFAULT false,
    current_period_end TIMESTAMP WITH TIME ZONE,
    cancelled_at TIMESTAMP WITH TIME ZONE,
    hosting_resource_subscription_status SMALLINT NOT NULL DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_hrs_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_hrs_item FOREIGN KEY (order_item_id, listing_id)
        REFERENCES order_items (id, listing_id) ON DELETE RESTRICT,
    CONSTRAINT fk_hrs_pool FOREIGN KEY (resource_pool_id, institution_id)
        REFERENCES consortium_resource_pools (id, provider_institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_hrs_wallet FOREIGN KEY (payment_wallet_id, payment_wallet_type, currency)
        REFERENCES wallets (id, wallet_type, currency) ON DELETE RESTRICT,
    CONSTRAINT chk_hosting_subscriber CHECK (num_nonnulls(subscriber_user_id, subscriber_institution_id) = 1),
    CONSTRAINT chk_hosting_autorenew CHECK (auto_renew = false OR payment_wallet_id IS NOT NULL),
    CONSTRAINT chk_hosting_cancelled CHECK (hosting_resource_subscription_status <> 2 OR cancelled_at IS NOT NULL) );
CREATE INDEX IF NOT EXISTS idx_hrs_pool ON hosting_resource_subscriptions(resource_pool_id, hosting_resource_subscription_status);

-- Yinelenen abonelik tahsilatlari
CREATE TABLE IF NOT EXISTS subscription_charges (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    saas_subscription_id UUID REFERENCES saas_active_subscriptions(id) ON DELETE RESTRICT,
    hosting_subscription_id UUID REFERENCES hosting_resource_subscriptions(id) ON DELETE RESTRICT,
    period_start TIMESTAMP WITH TIME ZONE NOT NULL,
    period_end TIMESTAMP WITH TIME ZONE NOT NULL,
    amount DECIMAL(18, 8) NOT NULL CHECK (amount > 0),
    tax_amount DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (tax_amount >= 0),
    currency SMALLINT NOT NULL,
    due_at TIMESTAMP WITH TIME ZONE NOT NULL,
    attempt_count SMALLINT NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
    charge_status SMALLINT NOT NULL DEFAULT 0,
    paid_at TIMESTAMP WITH TIME ZONE,
    transaction_id UUID,
    transaction_created_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_sc_transaction FOREIGN KEY (transaction_id, transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT chk_sc_subscription CHECK (num_nonnulls(saas_subscription_id, hosting_subscription_id) = 1),
    CONSTRAINT chk_sc_period CHECK (period_end > period_start),
    CONSTRAINT chk_sc_tx_pair CHECK ((transaction_id IS NULL) = (transaction_created_at IS NULL)),
    CONSTRAINT chk_sc_paid CHECK (charge_status <> 1 OR transaction_id IS NOT NULL) );
CREATE UNIQUE INDEX IF NOT EXISTS uq_sc_saas_period
    ON subscription_charges(saas_subscription_id, period_start) WHERE saas_subscription_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_sc_hosting_period
    ON subscription_charges(hosting_subscription_id, period_start) WHERE hosting_subscription_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_sc_due ON subscription_charges(due_at) WHERE charge_status = 0;

COMMIT;