-- ============================================================================
-- 024_orders_escrow.sql
-- Pazaryeri siparişleri, kalemler, bahis/bahis oran geçmişi, rezervasyon,
-- içerik lisansları, özel üretim detayları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Pazaryeri Siparis Yasam Dongusu
CREATE TABLE IF NOT EXISTS marketplace_orders (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_number VARCHAR(50) UNIQUE NOT NULL,
    customer_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    seller_institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    seller_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    branch_id UUID,
    assigned_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    sales_channel SMALLINT NOT NULL DEFAULT 0,
    payment_method SMALLINT NOT NULL DEFAULT 0,
    pos_session_id UUID,
    cash_tendered DECIMAL(18, 8) CHECK (cash_tendered IS NULL OR cash_tendered >= 0),
    change_given DECIMAL(18, 8) CHECK (change_given IS NULL OR change_given >= 0),
    escrow_id UUID,
    escrow_created_at TIMESTAMP WITH TIME ZONE,
    transaction_id UUID,
    transaction_created_at TIMESTAMP WITH TIME ZONE,
    order_status SMALLINT NOT NULL DEFAULT 0,
    subtotal_amount DECIMAL(18, 8) NOT NULL CHECK (subtotal_amount >= 0),
    tax_amount DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (tax_amount >= 0),
    total_amount NUMERIC(18, 8) NOT NULL CHECK (total_amount > 0),
    currency SMALLINT NOT NULL,
    order_details JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_order_seller CHECK (num_nonnulls(seller_institution_id, seller_user_id) = 1),
    CONSTRAINT uq_order_id_institution UNIQUE (id, seller_institution_id),
    CONSTRAINT uq_order_id_seller_user UNIQUE (id, seller_user_id),
    CONSTRAINT fk_order_branch FOREIGN KEY (branch_id, seller_institution_id)
        REFERENCES institution_branches (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_order_pos FOREIGN KEY (pos_session_id, seller_institution_id)
        REFERENCES pos_sessions (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_order_escrow FOREIGN KEY (escrow_id, escrow_created_at)
        REFERENCES escrow_records (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT fk_order_transaction FOREIGN KEY (transaction_id, transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT chk_order_escrow_pair CHECK ((escrow_id IS NULL) = (escrow_created_at IS NULL)),
    CONSTRAINT chk_order_tx_pair CHECK ((transaction_id IS NULL) = (transaction_created_at IS NULL)),
    CONSTRAINT chk_order_total CHECK (total_amount = subtotal_amount + tax_amount),
    CONSTRAINT chk_order_pos_cash CHECK (payment_method <> 1 OR
        (sales_channel = 1 AND pos_session_id IS NOT NULL AND cash_tendered IS NOT NULL AND change_given = cash_tendered - total_amount)),
    CONSTRAINT chk_order_private CHECK (seller_user_id IS NULL OR
        (branch_id IS NULL AND pos_session_id IS NULL AND sales_channel = 0 AND payment_method = 0)) );
CREATE INDEX IF NOT EXISTS idx_orders_branch ON marketplace_orders(branch_id);
CREATE INDEX IF NOT EXISTS idx_orders_pos_session ON marketplace_orders(pos_session_id) WHERE pos_session_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_orders_customer ON marketplace_orders(customer_user_id);
CREATE INDEX IF NOT EXISTS idx_orders_institution ON marketplace_orders(seller_institution_id) WHERE seller_institution_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_orders_seller_user ON marketplace_orders(seller_user_id) WHERE seller_user_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_orders_status ON marketplace_orders(order_status);
-- NOT: fk_order_pos → pos_sessions 028'de geleceği için bu FK 099_post_links.sql'de eklenir.
-- (pos_sessions bu dosyadan sonra geldiği için şimdilik doğrudan yazıldı, çalışır çünkü pos_sessions 028'de daha önce yoktu — düzeltme: aşağıya bkz.)

-- Siparis kalemleri
CREATE TABLE IF NOT EXISTS order_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL,
    listing_id UUID NOT NULL,
    seller_institution_id INTEGER,
    seller_user_id INTEGER,
    branch_id UUID,
    lot_no VARCHAR(50),
    quantity INTEGER NOT NULL CHECK (quantity > 0),
    unit_price_net DECIMAL(18, 8) NOT NULL CHECK (unit_price_net >= 0),
    tax_rate_rule_id INTEGER REFERENCES tax_rates_and_rules(id) ON DELETE RESTRICT,
    tax_amount DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (tax_amount >= 0),
    line_total DECIMAL(18, 8) NOT NULL CHECK (line_total >= 0),
    currency SMALLINT NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_oi_seller CHECK (num_nonnulls(seller_institution_id, seller_user_id) = 1),
    CONSTRAINT uq_oi_id_listing UNIQUE (id, listing_id),
    CONSTRAINT fk_oi_order_inst FOREIGN KEY (order_id, seller_institution_id)
        REFERENCES marketplace_orders (id, seller_institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_oi_order_user FOREIGN KEY (order_id, seller_user_id)
        REFERENCES marketplace_orders (id, seller_user_id) ON DELETE RESTRICT,
    CONSTRAINT fk_oi_listing_inst FOREIGN KEY (listing_id, seller_institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_oi_listing_user FOREIGN KEY (listing_id, seller_user_id)
        REFERENCES listings (id, seller_user_id) ON DELETE RESTRICT,
    CONSTRAINT fk_oi_branch FOREIGN KEY (branch_id, seller_institution_id)
        REFERENCES institution_branches (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_oi_line_total CHECK (line_total = quantity * unit_price_net + tax_amount) );
CREATE INDEX IF NOT EXISTS idx_oi_order ON order_items(order_id);
CREATE INDEX IF NOT EXISTS idx_oi_listing ON order_items(listing_id);

-- Bahis oran gecmisi
CREATE TABLE IF NOT EXISTS betting_odds_history (
    id BIGSERIAL PRIMARY KEY,
    listing_id UUID NOT NULL REFERENCES betting_market_details(listing_id) ON DELETE RESTRICT,
    odds DECIMAL(8, 4) NOT NULL CHECK (odds > 1.00),
    odds_locked BOOLEAN NOT NULL DEFAULT false,
    recorded_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    recorded_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_boh_listing ON betting_odds_history(listing_id, recorded_at DESC);

-- Bahis kaydi
CREATE TABLE IF NOT EXISTS betting_wagers (
    order_item_id UUID PRIMARY KEY,
    listing_id UUID NOT NULL REFERENCES betting_market_details(listing_id) ON DELETE RESTRICT,
    selection_code SMALLINT NOT NULL,
    stake_amount DECIMAL(18, 8) NOT NULL CHECK (stake_amount > 0),
    odds_at_placement DECIMAL(8, 4) NOT NULL CHECK (odds_at_placement > 1.00),
    odds_history_id BIGINT NOT NULL REFERENCES betting_odds_history(id) ON DELETE RESTRICT,
    potential_payout DECIMAL(18, 8) GENERATED ALWAYS AS ((stake_amount * odds_at_placement)::DECIMAL(18, 8)) STORED,
    wager_status SMALLINT NOT NULL DEFAULT 0,
    payout_transaction_id UUID,
    payout_transaction_created_at TIMESTAMP WITH TIME ZONE,
    settled_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_bw_item FOREIGN KEY (order_item_id, listing_id)
        REFERENCES order_items (id, listing_id) ON DELETE RESTRICT,
    CONSTRAINT fk_bw_payout_tx FOREIGN KEY (payout_transaction_id, payout_transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT chk_bw_payout_pair CHECK ((payout_transaction_id IS NULL) = (payout_transaction_created_at IS NULL)),
    CONSTRAINT chk_bw_won_paid CHECK (wager_status <> 1 OR payout_transaction_id IS NOT NULL) );
CREATE INDEX IF NOT EXISTS idx_bw_listing ON betting_wagers(listing_id, wager_status);

-- Kiralama / rezervasyon slotlari
CREATE TABLE IF NOT EXISTS booking_availability_slots (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    listing_id UUID NOT NULL,
    branch_id UUID NOT NULL,
    slot_start TIMESTAMP WITH TIME ZONE NOT NULL,
    slot_end TIMESTAMP WITH TIME ZONE NOT NULL,
    total_capacity INTEGER NOT NULL CHECK (total_capacity > 0),
    booked_capacity INTEGER NOT NULL DEFAULT 0 CHECK (booked_capacity >= 0),
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_bas_id_listing UNIQUE (id, listing_id),
    CONSTRAINT fk_bas_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_bas_branch FOREIGN KEY (branch_id, institution_id)
        REFERENCES institution_branches (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_slot_dates CHECK (slot_end > slot_start),
    CONSTRAINT chk_slot_capacity CHECK (booked_capacity <= total_capacity) );
CREATE UNIQUE INDEX IF NOT EXISTS uq_bas_slot ON booking_availability_slots(listing_id, branch_id, slot_start, slot_end);
CREATE INDEX IF NOT EXISTS idx_booking_slots_listing_time ON booking_availability_slots(listing_id, slot_start, slot_end);
CREATE INDEX IF NOT EXISTS idx_booking_slots_branch ON booking_availability_slots(branch_id);

-- Rezervasyon detayi
CREATE TABLE IF NOT EXISTS booking_details (
    order_item_id UUID PRIMARY KEY,
    listing_id UUID NOT NULL,
    availability_slot_id UUID NOT NULL,
    guest_or_party_count INTEGER CHECK (guest_or_party_count IS NULL OR guest_or_party_count > 0),
    check_in_at TIMESTAMP WITH TIME ZONE,
    check_out_at TIMESTAMP WITH TIME ZONE,
    cancellation_policy SMALLINT NOT NULL DEFAULT 0,
    cancelled_at TIMESTAMP WITH TIME ZONE,
    cancellation_reason TEXT,
    no_show BOOLEAN NOT NULL DEFAULT false,
    refund_amount DECIMAL(18, 8) CHECK (refund_amount IS NULL OR refund_amount >= 0),
    refund_transaction_id UUID,
    refund_transaction_created_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_bd_item FOREIGN KEY (order_item_id, listing_id)
        REFERENCES order_items (id, listing_id) ON DELETE RESTRICT,
    CONSTRAINT fk_bd_slot FOREIGN KEY (availability_slot_id, listing_id)
        REFERENCES booking_availability_slots (id, listing_id) ON DELETE RESTRICT,
    CONSTRAINT fk_bd_refund_tx FOREIGN KEY (refund_transaction_id, refund_transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT chk_bd_refund_pair CHECK ((refund_transaction_id IS NULL) = (refund_transaction_created_at IS NULL)),
    CONSTRAINT chk_bd_times CHECK (check_out_at IS NULL OR check_in_at IS NULL OR check_out_at > check_in_at),
    CONSTRAINT chk_bd_cancel_state CHECK (cancelled_at IS NULL OR no_show = false),
    CONSTRAINT chk_bd_refund_needs_cancel CHECK (refund_amount IS NULL OR cancelled_at IS NOT NULL OR no_show) );
CREATE INDEX IF NOT EXISTS idx_bd_slot ON booking_details(availability_slot_id);

-- Kullanicinin satin aldigi goruntuleme/erisim hakki
CREATE TABLE IF NOT EXISTS content_view_licenses (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_item_id UUID NOT NULL UNIQUE,
    listing_id UUID NOT NULL REFERENCES content_listing_details(listing_id) ON DELETE RESTRICT,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    granted_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    expires_at TIMESTAMP WITH TIME ZONE,
    revoked_at TIMESTAMP WITH TIME ZONE,
    revoke_reason TEXT,
    CONSTRAINT fk_cvl_item FOREIGN KEY (order_item_id, listing_id)
        REFERENCES order_items (id, listing_id) ON DELETE RESTRICT );
CREATE INDEX IF NOT EXISTS idx_content_licenses_user ON content_view_licenses(user_id, listing_id);

-- Ozel siparis urunlerinin detaylari
CREATE TABLE IF NOT EXISTS custom_production_details (
    order_item_id UUID PRIMARY KEY,
    institution_id INTEGER NOT NULL,
    listing_id UUID NOT NULL,
    production_run_id UUID,
    spec_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    proof_required BOOLEAN NOT NULL DEFAULT true,
    proof_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    proof_approved_at TIMESTAMP WITH TIME ZONE,
    estimated_completion_date DATE,
    actual_completion_date DATE,
    custom_production_detail_status SMALLINT NOT NULL DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_cpd_item FOREIGN KEY (order_item_id, listing_id)
        REFERENCES order_items (id, listing_id) ON DELETE RESTRICT,
    CONSTRAINT fk_cpd_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_cpd_run FOREIGN KEY (production_run_id, institution_id)
        REFERENCES production_runs (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_cpd_proof CHECK (proof_approved_at IS NULL OR proof_media_id IS NOT NULL) );
-- NOT: production_runs 029'da geleceği için fk_cpd_run 099_post_links.sql'de eklenir.

COMMIT;