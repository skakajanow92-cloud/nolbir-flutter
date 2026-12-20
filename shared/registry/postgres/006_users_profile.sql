-- ============================================================================
-- 006_users_profile.sql
-- Kullanıcı belgeleri, doğrulama seviyeleri, kimlik doğrulama oturumları,
-- doğrulama gereksinimleri, profil fotoğrafı doğrulama.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Kullanicinin ulke bazli belgeleri
CREATE TABLE IF NOT EXISTS user_country_documents (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    country_code SMALLINT NOT NULL,
    document_type SMALLINT NOT NULL DEFAULT 0,
    document_number VARCHAR(100),
    media_asset_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    valid_from DATE,
    valid_until DATE,
    verification_status SMALLINT NOT NULL DEFAULT 0,
    reviewed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    reviewed_at TIMESTAMP WITH TIME ZONE,
    rejection_reason TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_ucd_dates CHECK (valid_until IS NULL OR valid_from IS NULL OR valid_until >= valid_from) );
CREATE INDEX IF NOT EXISTS idx_ucd_user ON user_country_documents(user_id, country_code, verification_status);
CREATE INDEX IF NOT EXISTS idx_ucd_expiry ON user_country_documents(valid_until) WHERE valid_until IS NOT NULL;

-- KULLANICI/KURUM DOĞRULAMA VE DENETİM OTURUMLARI
CREATE TABLE IF NOT EXISTS identity_verification_sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    target_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    conducted_by_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    branch_id UUID,
    verification_method SMALLINT NOT NULL,
    target_verification_tier SMALLINT NOT NULL,
    scheduled_at TIMESTAMP WITH TIME ZONE,
    conducted_at TIMESTAMP WITH TIME ZONE,
    recording_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    session_status SMALLINT NOT NULL DEFAULT 0,
    worker_notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_ivs_live_call_needs_recording CHECK (
        NOT (verification_method = 1 AND session_status = 1 AND recording_media_id IS NULL) ) );
CREATE INDEX IF NOT EXISTS idx_ivs_target_user ON identity_verification_sessions(target_user_id);
CREATE INDEX IF NOT EXISTS idx_ivs_worker ON identity_verification_sessions(conducted_by_user_id);
-- NOT: branch_id FK'si institution_branches dosyasından sonra 099_post_links.sql'de eklenir.

CREATE TABLE IF NOT EXISTS user_verification_levels (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    verification_level SMALLINT NOT NULL,
    level_status SMALLINT NOT NULL DEFAULT 0,
    document_id UUID REFERENCES user_country_documents(id) ON DELETE RESTRICT,
    session_id UUID REFERENCES identity_verification_sessions(id),
    verified_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP,
    valid_until TIMESTAMP WITH TIME ZONE,
    revoked_reason TEXT,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_uvl_valid CHECK ((verification_level NOT IN (2, 3) OR document_id IS NOT NULL)
        AND (verification_level <> 4 OR session_id IS NOT NULL)));
CREATE UNIQUE INDEX IF NOT EXISTS uq_uvl_valid ON user_verification_levels(user_id, verification_level) WHERE level_status = 0;

-- Hangi işlem hangi seviyeyi ister
CREATE TABLE IF NOT EXISTS verification_requirements (
    id SERIAL PRIMARY KEY,
    operation_type SMALLINT NOT NULL,
    country_code SMALLINT,
    required_level SMALLINT NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT true,
    effective_from DATE NOT NULL,
    effective_until DATE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_vr_dates CHECK (effective_until IS NULL OR effective_until >= effective_from) );
CREATE INDEX IF NOT EXISTS idx_vr_lookup ON verification_requirements(operation_type, country_code, is_active);

-- Profil fotoğrafı doğrulama (yüz karşılaştırma — AI analiz servisine kuyruk)
CREATE TABLE IF NOT EXISTS user_profile_photo_verifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    profile_media_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    identity_document_id UUID REFERENCES user_country_documents(id) ON DELETE RESTRICT,
    ai_match_score NUMERIC(5,4) CHECK (ai_match_score IS NULL OR (ai_match_score >= 0 AND ai_match_score <= 1)),
    verification_status SMALLINT NOT NULL DEFAULT 0,
    reviewed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    reviewed_at TIMESTAMP WITH TIME ZONE,
    rejection_reason TEXT,
    approved_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_uppv_user_media UNIQUE (user_id, profile_media_id) );
CREATE INDEX IF NOT EXISTS idx_uppv_user ON user_profile_photo_verifications(user_id, verification_status);
CREATE UNIQUE INDEX IF NOT EXISTS uq_uppv_approved
    ON user_profile_photo_verifications(user_id) WHERE verification_status = 1;

COMMIT;