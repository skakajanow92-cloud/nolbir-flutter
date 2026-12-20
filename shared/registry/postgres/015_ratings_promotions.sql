-- ============================================================================
-- 015_ratings_promotions.sql
-- Değerlendirmeler ve promosyon kampanyaları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Sistem içerisindeki tarafların birbirini karşılıklı puanlama bilgileri
CREATE TABLE IF NOT EXISTS ratings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    category_code SMALLINT NOT NULL,
    reference_transaction_id UUID,
    reference_transaction_created_at TIMESTAMP WITH TIME ZONE,
    evaluator_type SMALLINT NOT NULL,
    evaluator_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    evaluator_institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    target_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    target_institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    target_type SMALLINT NOT NULL,
    score DECIMAL(3, 2) NOT NULL CHECK (score >= 1.00 AND score <= 5.00),
    trust_score DECIMAL(5, 2) CHECK (trust_score >= 0.00 AND trust_score <= 100.00),
    review_title VARCHAR(150),
    review_comment TEXT,
    proof_media_ids UUID[],
    rating_status SMALLINT DEFAULT 0,
    is_anonymous BOOLEAN NOT NULL DEFAULT false,
    moderated_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    moderation_reason TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_evaluator_ref CHECK (
        (evaluator_user_id IS NOT NULL AND evaluator_institution_id IS NULL) OR
        (evaluator_institution_id IS NOT NULL AND evaluator_user_id IS NULL) ),
    CONSTRAINT chk_target_ref CHECK (
        (target_user_id IS NOT NULL AND target_institution_id IS NULL) OR
        (target_institution_id IS NOT NULL AND target_user_id IS NULL) ),
    CONSTRAINT fk_ratings_transaction FOREIGN KEY (reference_transaction_id, reference_transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT );
CREATE INDEX IF NOT EXISTS idx_ratings_category ON ratings(category_code);
CREATE INDEX IF NOT EXISTS idx_ratings_target_user ON ratings(target_user_id) WHERE target_user_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_ratings_target_inst ON ratings(target_institution_id) WHERE target_institution_id IS NOT NULL;

-- Sirketler arasi kampanya promosyonlari
CREATE TABLE IF NOT EXISTS promotions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    issuer_institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    campaign_code VARCHAR(50) UNIQUE NOT NULL,
    created_by_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    campaign_title VARCHAR(150) NOT NULL,
    description TEXT,
    campaign_scope SMALLINT NOT NULL DEFAULT 0,
    target_institution_ids INTEGER[] DEFAULT '{}',
    discount_type SMALLINT NOT NULL DEFAULT 0,
    discount_value DECIMAL(18, 8) NOT NULL CHECK (discount_type <> 0 OR discount_value <= 1),
    currency SMALLINT DEFAULT 0,
    min_order_amount DECIMAL(18, 8) DEFAULT 0.00 CHECK (min_order_amount >= 0),
    max_discount_amount DECIMAL(18, 8),
    min_user_reputation_score DECIMAL(3, 2) DEFAULT 1.00 CHECK (min_user_reputation_score BETWEEN 1.00 AND 5.00),
    required_user_badge_level SMALLINT,
    max_total_uses INTEGER CHECK (max_total_uses > 0),
    current_uses INTEGER DEFAULT 0 CHECK (current_uses >= 0),
    max_uses_per_user INTEGER DEFAULT 1 CHECK (max_uses_per_user > 0),
    promotion_starts_at TIMESTAMP WITH TIME ZONE NOT NULL,
    promotion_expires_at TIMESTAMP WITH TIME ZONE NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_promo_dates CHECK (promotion_expires_at > promotion_starts_at) );
CREATE INDEX IF NOT EXISTS idx_promotions_code ON promotions(campaign_code);

-- Promosyon kullanim bilgileri
CREATE TABLE IF NOT EXISTS promotion_redemptions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    promotion_id UUID NOT NULL REFERENCES promotions(id) ON DELETE RESTRICT,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    redeemed_institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    transaction_id UUID NOT NULL,
    transaction_created_at TIMESTAMP WITH TIME ZONE NOT NULL,
    applied_discount_amount DECIMAL(18, 8) NOT NULL CHECK (applied_discount_amount >= 0),
    currency SMALLINT NOT NULL DEFAULT 0,
    used_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_redemption_transaction FOREIGN KEY (transaction_id, transaction_created_at)
        REFERENCES transactions (id, created_at) ON DELETE RESTRICT,
    CONSTRAINT uq_prom_id_trn_id_created_at UNIQUE (promotion_id, transaction_id, transaction_created_at));
CREATE INDEX IF NOT EXISTS idx_redemptions_promo ON promotion_redemptions(promotion_id);
CREATE INDEX IF NOT EXISTS idx_redemptions_user ON promotion_redemptions(user_id);
CREATE INDEX IF NOT EXISTS idx_redemptions_inst ON promotion_redemptions(redeemed_institution_id);

COMMIT;