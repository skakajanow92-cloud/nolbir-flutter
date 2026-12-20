-- ============================================================================
-- 022_listings_core.sql
-- İlan çekirdek: kategori-ülke kuralları, listings, medya, ikinci el ilanlar,
-- bireysel satıcı profilleri.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Kategori x ulke kurallari
CREATE TABLE IF NOT EXISTS category_country_rules (
    id SERIAL PRIMARY KEY,
    category_code SMALLINT NOT NULL,
    country_code SMALLINT,
    is_allowed BOOLEAN NOT NULL DEFAULT false,
    required_permit_type SMALLINT,
    min_seller_verification_level SMALLINT,
    min_buyer_verification_level SMALLINT,
    allow_private_seller BOOLEAN NOT NULL DEFAULT false,
    min_buyer_age SMALLINT CHECK (min_buyer_age IS NULL OR min_buyer_age >= 0),
    requires_contract_type SMALLINT,
    effective_from DATE NOT NULL,
    effective_until DATE,
    notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_ccr_dates CHECK (effective_until IS NULL OR effective_until >= effective_from) );
CREATE UNIQUE INDEX IF NOT EXISTS uq_ccr_rule
    ON category_country_rules (category_code, (COALESCE(country_code, -1)), effective_from);
CREATE INDEX IF NOT EXISTS idx_ccr_lookup ON category_country_rules(category_code, country_code);

-- Sistemin genel urun bilgileri
CREATE TABLE IF NOT EXISTS listings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    seller_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    category_code SMALLINT NOT NULL,
    country_code SMALLINT NOT NULL,
    listing_title VARCHAR(200) NOT NULL,
    listing_description TEXT,
    price DECIMAL(18, 8) NOT NULL CHECK (price >= 0),
    currency SMALLINT NOT NULL,
    tax_category_code SMALLINT NOT NULL DEFAULT 0,
    price_includes_tax BOOLEAN NOT NULL DEFAULT true,
    is_service BOOLEAN NOT NULL DEFAULT false,
    item_condition SMALLINT NOT NULL DEFAULT 0,
    quantity_available INTEGER CHECK (quantity_available IS NULL OR quantity_available >= 0),
    attributes JSONB NOT NULL DEFAULT '{}'::jsonb,
    listing_status SMALLINT NOT NULL DEFAULT 0,
    reviewed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    reviewed_at TIMESTAMP WITH TIME ZONE,
    rejection_reason TEXT,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_listing_seller CHECK (num_nonnulls(institution_id, seller_user_id) = 1),
    CONSTRAINT chk_listing_private_rules CHECK (seller_user_id IS NULL OR (is_service = false AND quantity_available IS NOT NULL)),
    CONSTRAINT chk_listing_institution_stock CHECK (institution_id IS NULL OR quantity_available IS NULL),
    CONSTRAINT uq_listing_id_institution UNIQUE (id, institution_id),
    CONSTRAINT uq_listing_id_seller_user UNIQUE (id, seller_user_id) );
CREATE INDEX IF NOT EXISTS idx_listings_browse ON listings(category_code, country_code, listing_status) WHERE is_active = true;
CREATE INDEX IF NOT EXISTS idx_listings_institution ON listings(institution_id, listing_status) WHERE institution_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_listings_seller_user ON listings(seller_user_id, listing_status) WHERE seller_user_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_listings_attributes_gin ON listings USING GIN (attributes);

-- Ilan gorselleri ve belgeleri
CREATE TABLE IF NOT EXISTS listing_media (
    listing_id UUID NOT NULL REFERENCES listings(id) ON DELETE RESTRICT,
    media_asset_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    media_role SMALLINT NOT NULL DEFAULT 0,
    sort_order SMALLINT NOT NULL DEFAULT 0,
    PRIMARY KEY (listing_id, media_asset_id) );
CREATE UNIQUE INDEX IF NOT EXISTS uq_listing_cover ON listing_media(listing_id) WHERE media_role = 1;

-- İkinci el bireysel ilan
CREATE TABLE IF NOT EXISTS second_hand_listings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    seller_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    category_code SMALLINT NOT NULL,
    country_code SMALLINT NOT NULL,
    title VARCHAR(200) NOT NULL,
    description TEXT,
    price DECIMAL(18, 8) NOT NULL CHECK (price >= 0),
    currency SMALLINT NOT NULL,
    item_condition SMALLINT NOT NULL DEFAULT 1,
    listing_status SMALLINT NOT NULL DEFAULT 0,
    location_city VARCHAR(100),
    location_lat DECIMAL(9, 6),
    location_lng DECIMAL(9, 6),
    view_count INTEGER NOT NULL DEFAULT 0 CHECK (view_count >= 0),
    expires_at TIMESTAMP WITH TIME ZONE,
    sold_at TIMESTAMP WITH TIME ZONE,
    deleted_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_shl_seller ON second_hand_listings(seller_user_id, listing_status);
CREATE INDEX IF NOT EXISTS idx_shl_browse ON second_hand_listings(category_code, country_code, listing_status)
    WHERE listing_status = 1;
CREATE INDEX IF NOT EXISTS idx_shl_expiry ON second_hand_listings(expires_at)
    WHERE expires_at IS NOT NULL AND listing_status = 1;

-- İkinci el ilan ↔ medya
CREATE TABLE IF NOT EXISTS second_hand_listing_media (
    listing_id UUID NOT NULL REFERENCES second_hand_listings(id) ON DELETE RESTRICT,
    media_asset_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    media_role SMALLINT NOT NULL DEFAULT 0,
    sort_order SMALLINT NOT NULL DEFAULT 0,
    PRIMARY KEY (listing_id, media_asset_id) );
CREATE INDEX IF NOT EXISTS idx_shlm_listing ON second_hand_listing_media(listing_id, media_role, sort_order);
CREATE UNIQUE INDEX IF NOT EXISTS uq_shlm_cover
    ON second_hand_listing_media(listing_id) WHERE media_role = 0;
CREATE UNIQUE INDEX IF NOT EXISTS uq_shlm_video
    ON second_hand_listing_media(listing_id) WHERE media_role = 2;

-- Bireysel saticilarin durumu
CREATE TABLE IF NOT EXISTS private_seller_profiles (
    user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE RESTRICT,
    country_code SMALLINT NOT NULL,
    seller_status SMALLINT NOT NULL DEFAULT 0,
    converted_institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    status_reason TEXT,
    activated_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_psp_converted CHECK (seller_status <> 3 OR converted_institution_id IS NOT NULL) );

COMMIT;