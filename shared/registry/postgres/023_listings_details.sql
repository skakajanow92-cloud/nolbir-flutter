-- ============================================================================
-- 023_listings_details.sql
-- İlan detay tabloları: medikal, gayrimenkul, finansal enstrüman, bahis,
-- dijital içerik, hizmet, eğitim, sigorta ürün detayları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Medikal & Eczane
CREATE TABLE IF NOT EXISTS medical_listing_details (
    listing_id UUID PRIMARY KEY,
    institution_id INTEGER NOT NULL,
    requires_prescription BOOLEAN NOT NULL DEFAULT false,
    permit_id UUID,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_mld_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_mld_permit FOREIGN KEY (permit_id, institution_id)
        REFERENCES institution_business_permits (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_mld_permit_required CHECK (NOT requires_prescription OR permit_id IS NOT NULL) );

-- Gayrimenkul
CREATE TABLE IF NOT EXISTS real_estate_listing_details (
    listing_id UUID PRIMARY KEY,
    institution_id INTEGER NOT NULL,
    property_type SMALLINT NOT NULL DEFAULT 0,
    listing_kind SMALLINT NOT NULL DEFAULT 0,
    square_meters DECIMAL(10, 2) CHECK (square_meters > 0),
    room_count SMALLINT,
    latitude DECIMAL(9, 6),
    longitude DECIMAL(9, 6),
    title_deed_status SMALLINT NOT NULL DEFAULT 0,
    title_deed_media_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    fixed_asset_id UUID REFERENCES fixed_assets(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_reld_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT );
CREATE INDEX IF NOT EXISTS idx_real_estate_location ON real_estate_listing_details(latitude, longitude);

-- Finansal enstrumanlar
CREATE TABLE IF NOT EXISTS financial_instrument_details (
    listing_id UUID PRIMARY KEY,
    institution_id INTEGER NOT NULL,
    instrument_type SMALLINT NOT NULL DEFAULT 0,
    permit_id UUID NOT NULL,
    maturity_months INTEGER CHECK (maturity_months IS NULL OR maturity_months > 0),
    interest_rate DECIMAL(7, 4) CHECK (interest_rate >= 0),
    risk_score SMALLINT CHECK (risk_score BETWEEN 1 AND 10),
    disclosure_media_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_fid_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_fid_permit FOREIGN KEY (permit_id, institution_id)
        REFERENCES institution_business_permits (id, institution_id) ON DELETE RESTRICT );

-- Bahis/Kumar market detayi
CREATE TABLE IF NOT EXISTS betting_market_details (
    listing_id UUID PRIMARY KEY,
    institution_id INTEGER NOT NULL,
    permit_id UUID NOT NULL,
    event_reference VARCHAR(100) NOT NULL,
    market_type SMALLINT NOT NULL DEFAULT 0,
    current_odds DECIMAL(8, 4) NOT NULL CHECK (current_odds > 1.00),
    odds_locked BOOLEAN NOT NULL DEFAULT false,
    settles_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_bmd_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_bmd_permit FOREIGN KEY (permit_id, institution_id)
        REFERENCES institution_business_permits (id, institution_id) ON DELETE RESTRICT );

-- Dijital icerik detayi
CREATE TABLE IF NOT EXISTS content_listing_details (
    listing_id UUID PRIMARY KEY,
    institution_id INTEGER NOT NULL,
    content_type SMALLINT NOT NULL DEFAULT 0,
    duration_seconds INTEGER CHECK (duration_seconds IS NULL OR duration_seconds > 0),
    release_date DATE,
    usage_license_type SMALLINT NOT NULL DEFAULT 0,
    rights_scope SMALLINT NOT NULL DEFAULT 0,
    rights_expires_at TIMESTAMP WITH TIME ZONE,
    rights_proof_media_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    primary_media_asset_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_cld_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT );

-- Icerik hak bolgeleri
CREATE TABLE IF NOT EXISTS content_listing_territories (
    listing_id UUID NOT NULL REFERENCES content_listing_details(listing_id) ON DELETE RESTRICT,
    country_code SMALLINT NOT NULL,
    PRIMARY KEY (listing_id, country_code) );

-- Profesyonel hizmet detayi
CREATE TABLE IF NOT EXISTS service_engagement_details (
    order_item_id UUID PRIMARY KEY,
    listing_id UUID NOT NULL,
    engagement_type SMALLINT NOT NULL DEFAULT 0,
    scope_description TEXT NOT NULL,
    estimated_hours DECIMAL(8, 2) CHECK (estimated_hours IS NULL OR estimated_hours > 0),
    hourly_rate DECIMAL(18, 8) CHECK (hourly_rate IS NULL OR hourly_rate >= 0),
    start_date DATE,
    target_end_date DATE,
    actual_end_date DATE,
    service_engagement_detail_status SMALLINT NOT NULL DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_sed_item FOREIGN KEY (order_item_id, listing_id)
        REFERENCES order_items (id, listing_id) ON DELETE RESTRICT,
    CONSTRAINT chk_engagement_dates CHECK (target_end_date IS NULL OR start_date IS NULL OR target_end_date >= start_date),
    CONSTRAINT chk_engagement_actual CHECK (actual_end_date IS NULL OR start_date IS NULL OR actual_end_date >= start_date) );
-- NOT: order_items 024'te geleceği için bu FK 099_post_links.sql'de eklenir.

-- Hizmet asamalari
CREATE TABLE IF NOT EXISTS service_engagement_milestones (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_item_id UUID NOT NULL REFERENCES service_engagement_details(order_item_id) ON DELETE RESTRICT,
    milestone_title VARCHAR(150) NOT NULL,
    due_date DATE,
    amount DECIMAL(18, 8) NOT NULL CHECK (amount >= 0),
    currency SMALLINT NOT NULL,
    service_engagement_milestone_status SMALLINT NOT NULL DEFAULT 0,
    escrow_id UUID,
    escrow_created_at TIMESTAMP WITH TIME ZONE,
    release_transaction_id UUID,
    release_transaction_created_at TIMESTAMP WITH TIME ZONE,
    delivered_at TIMESTAMP WITH TIME ZONE,
    approved_at TIMESTAMP WITH TIME ZONE,
    completed_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_sem_escrow FOREIGN KEY (escrow_id, escrow_created_at)
        REFERENCES escrow_records (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT fk_sem_release_tx FOREIGN KEY (release_transaction_id, release_transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT chk_sem_escrow_pair CHECK ((escrow_id IS NULL) = (escrow_created_at IS NULL)),
    CONSTRAINT chk_sem_release_pair CHECK ((release_transaction_id IS NULL) = (release_transaction_created_at IS NULL)),
    CONSTRAINT chk_sem_paid CHECK (service_engagement_milestone_status <> 3 OR release_transaction_id IS NOT NULL) );
CREATE INDEX IF NOT EXISTS idx_milestones_order_item ON service_engagement_milestones(order_item_id);

-- Egitim hizmetleri detayi
CREATE TABLE IF NOT EXISTS education_program_details (
    listing_id UUID PRIMARY KEY,
    institution_id INTEGER NOT NULL,
    program_type SMALLINT NOT NULL DEFAULT 0,
    accreditation_permit_id UUID,
    duration_weeks INTEGER CHECK (duration_weeks IS NULL OR duration_weeks > 0),
    credit_hours DECIMAL(6, 2) CHECK (credit_hours IS NULL OR credit_hours >= 0),
    max_enrollment INTEGER CHECK (max_enrollment IS NULL OR max_enrollment > 0),
    current_enrollment INTEGER NOT NULL DEFAULT 0 CHECK (current_enrollment >= 0),
    instructor_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_epd_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_epd_permit FOREIGN KEY (accreditation_permit_id, institution_id)
        REFERENCES institution_business_permits (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_epd_accreditation CHECK (program_type NOT IN (1, 2) OR accreditation_permit_id IS NOT NULL),
    CONSTRAINT chk_enrollment_capacity CHECK (max_enrollment IS NULL OR current_enrollment <= max_enrollment) );

-- Egitim kayitlari
CREATE TABLE IF NOT EXISTS education_enrollments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_item_id UUID NOT NULL UNIQUE,
    listing_id UUID NOT NULL REFERENCES education_program_details(listing_id) ON DELETE RESTRICT,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    enrollment_status SMALLINT NOT NULL DEFAULT 0,
    enrolled_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    completed_at TIMESTAMP WITH TIME ZONE,
    certificate_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    CONSTRAINT fk_ee_item FOREIGN KEY (order_item_id, listing_id)
        REFERENCES order_items (id, listing_id) ON DELETE RESTRICT,
    CONSTRAINT chk_ee_completed CHECK (enrollment_status <> 2 OR completed_at IS NOT NULL) );
CREATE UNIQUE INDEX IF NOT EXISTS uq_enrollment_active
    ON education_enrollments(listing_id, user_id) WHERE enrollment_status <> 3;
CREATE INDEX IF NOT EXISTS idx_enrollments_user ON education_enrollments(user_id);
-- NOT: order_items 024'te geleceği için fk_ee_item 099_post_links.sql'de eklenir.

-- Sigorta urunu detayi
CREATE TABLE IF NOT EXISTS insurance_product_details (
    listing_id UUID PRIMARY KEY,
    institution_id INTEGER NOT NULL,
    permit_id UUID NOT NULL,
    insured_subject_type SMALLINT NOT NULL DEFAULT 0,
    coverage_scope_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    deductible_amount DECIMAL(18, 8) NOT NULL DEFAULT 0.00 CHECK (deductible_amount >= 0),
    max_coverage_amount DECIMAL(18, 8) NOT NULL CHECK (max_coverage_amount > 0),
    currency SMALLINT NOT NULL,
    waiting_period_days INTEGER NOT NULL DEFAULT 0 CHECK (waiting_period_days >= 0),
    terms_media_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_ipd_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_ipd_permit FOREIGN KEY (permit_id, institution_id)
        REFERENCES institution_business_permits (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT uq_ipd_listing_subject UNIQUE (listing_id, insured_subject_type) );

COMMIT;