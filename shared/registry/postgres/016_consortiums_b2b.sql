-- ============================================================================
-- 016_consortiums_b2b.sql
-- Konsorsiyumlar, üyelikler, kaynak havuzları, B2B anlaşmalar,
-- kaynak kullanımı, distribütör ilişkileri ve stok senkron logları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Sirketlerin kendi aralarindaki konsortiumlar
CREATE TABLE IF NOT EXISTS consortiums (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    consortium_name VARCHAR(150) NOT NULL,
    consortium_code VARCHAR(50) UNIQUE NOT NULL,
    consortium_type SMALLINT NOT NULL DEFAULT 0,
    lead_institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    consortium_description TEXT,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_consortiums_code ON consortiums(consortium_code);

-- Konsorsiyuma uyelik bilgileri
CREATE TABLE IF NOT EXISTS consortium_members (
    id SERIAL PRIMARY KEY,
    consortium_id UUID NOT NULL REFERENCES consortiums(id) ON DELETE RESTRICT,
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    role_title SMALLINT DEFAULT 0,
    joined_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    is_active BOOLEAN NOT NULL DEFAULT true,
    CONSTRAINT unq_consortium_institution UNIQUE (consortium_id, institution_id) );
CREATE INDEX IF NOT EXISTS idx_cm_consortium ON consortium_members(consortium_id);
CREATE INDEX IF NOT EXISTS idx_cm_institution ON consortium_members(institution_id);

-- Konsorsiyum kaynak havuzlari
CREATE TABLE IF NOT EXISTS consortium_resource_pools (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    consortium_id UUID NOT NULL REFERENCES consortiums(id) ON DELETE RESTRICT,
    provider_institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    resource_type SMALLINT NOT NULL,
    resource_name VARCHAR(150) NOT NULL,
    total_capacity DECIMAL(18, 8) NOT NULL CHECK (total_capacity > 0),
    available_capacity DECIMAL(18, 8) NOT NULL CHECK (available_capacity >= 0),
    unit_type SMALLINT NOT NULL DEFAULT 0,
    b2b_unit_price DECIMAL(18, 8) NOT NULL CHECK (b2b_unit_price >= 0),
    currency SMALLINT DEFAULT 0,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_crp_con_id_pi_id FOREIGN KEY (consortium_id, provider_institution_id)
         REFERENCES consortium_members (consortium_id, institution_id),
    CONSTRAINT uq_crp_id_provider UNIQUE (id, provider_institution_id),
    CONSTRAINT chk_pool_capacity CHECK (available_capacity <= total_capacity) );
CREATE INDEX IF NOT EXISTS idx_crp_consortium ON consortium_resource_pools(consortium_id);
CREATE INDEX IF NOT EXISTS idx_crp_provider ON consortium_resource_pools(provider_institution_id);

-- Farklı sektördeki kurumların B2B anlaşmaları
CREATE TABLE IF NOT EXISTS b2b_corporate_agreements (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    buyer_institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    seller_institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    agreement_title VARCHAR(150) NOT NULL,
    agreement_target SMALLINT NOT NULL DEFAULT 0,
    discount_percentage DECIMAL(5, 4) DEFAULT 0.0000 CHECK (discount_percentage BETWEEN 0.0000 AND 1.0000),
    custom_price_tier_json JSONB DEFAULT '{}'::jsonb,
    valid_from TIMESTAMP WITH TIME ZONE NOT NULL,
    valid_until TIMESTAMP WITH TIME ZONE NOT NULL,
    agreement_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_b2b_institutions CHECK (buyer_institution_id <> seller_institution_id),
    CONSTRAINT uq_b2b_id_parties UNIQUE (id, buyer_institution_id, seller_institution_id),
    CONSTRAINT chk_b2b_dates CHECK (valid_until > valid_from) );
CREATE INDEX IF NOT EXISTS idx_b2b_buyer ON b2b_corporate_agreements(buyer_institution_id);
CREATE INDEX IF NOT EXISTS idx_b2b_seller ON b2b_corporate_agreements(seller_institution_id);

-- Konsorsiyum kaynak kullanimi loglari
CREATE TABLE IF NOT EXISTS consortium_resource_usage (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    pool_id UUID REFERENCES consortium_resource_pools(id) ON DELETE RESTRICT,
    agreement_id UUID REFERENCES b2b_corporate_agreements(id) ON DELETE RESTRICT,
    consumer_institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    beneficiary_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    requested_amount DECIMAL(18, 8) NOT NULL CHECK (requested_amount > 0),
    total_b2b_cost DECIMAL(18, 8) NOT NULL CHECK (total_b2b_cost >= 0),
    currency SMALLINT DEFAULT 0,
    transaction_id UUID NOT NULL,
    transaction_created_at TIMESTAMP WITH TIME ZONE NOT NULL,
    consortium_resource_usage_status SMALLINT NOT NULL DEFAULT 0,
    used_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_cru_pool_agreement_nonnull CHECK (num_nonnulls(pool_id, agreement_id) >= 1),
    CONSTRAINT fk_cru_transaction FOREIGN KEY (transaction_id, transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT );
CREATE INDEX IF NOT EXISTS idx_cru_consumer ON consortium_resource_usage(consumer_institution_id);
CREATE INDEX IF NOT EXISTS idx_cru_transaction ON consortium_resource_usage(transaction_id);

-- Uretici - distributor iliskileri
CREATE TABLE IF NOT EXISTS distributor_relationships (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    manufacturer_institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    distributor_institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    b2b_agreement_id UUID,
    minimum_order_quantity DECIMAL(18, 4) CHECK (minimum_order_quantity IS NULL OR minimum_order_quantity > 0),
    price_tier_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    payment_terms_days INTEGER NOT NULL DEFAULT 0 CHECK (payment_terms_days >= 0),
    delivery_frequency SMALLINT NOT NULL DEFAULT 0,
    is_active BOOLEAN NOT NULL DEFAULT true,
    started_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    ended_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_distributor_institutions CHECK (manufacturer_institution_id <> distributor_institution_id),
    CONSTRAINT chk_distrel_dates CHECK (ended_at IS NULL OR ended_at >= started_at),
    CONSTRAINT uq_distrel_id_manufacturer UNIQUE (id, manufacturer_institution_id),
    CONSTRAINT fk_distrel_agreement FOREIGN KEY (b2b_agreement_id, distributor_institution_id, manufacturer_institution_id)
        REFERENCES b2b_corporate_agreements (id, buyer_institution_id, seller_institution_id) ON DELETE RESTRICT );
CREATE UNIQUE INDEX IF NOT EXISTS uq_distrel_active
    ON distributor_relationships(manufacturer_institution_id, distributor_institution_id) WHERE is_active;
CREATE INDEX IF NOT EXISTS idx_dist_rel_distributor ON distributor_relationships(distributor_institution_id);

-- Distributorun bildirdigi stok bilgileri (sadece ekleme)
CREATE TABLE IF NOT EXISTS distributor_stock_sync_log (
    id BIGSERIAL PRIMARY KEY,
    manufacturer_institution_id INTEGER NOT NULL,
    distributor_relationship_id UUID NOT NULL,
    listing_id UUID NOT NULL,
    reported_stock_quantity INTEGER NOT NULL CHECK (reported_stock_quantity >= 0),
    sync_source SMALLINT NOT NULL DEFAULT 0,
    synced_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_dssl_relationship FOREIGN KEY (distributor_relationship_id, manufacturer_institution_id)
        REFERENCES distributor_relationships (id, manufacturer_institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_dssl_listing FOREIGN KEY (listing_id, manufacturer_institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT );
CREATE INDEX IF NOT EXISTS idx_dist_stock_sync_relationship
    ON distributor_stock_sync_log(distributor_relationship_id, listing_id, synced_at DESC);
-- NOT: listings tablosu 022'de geleceği için bu FK 099_post_links.sql'de eklenir.

COMMIT;