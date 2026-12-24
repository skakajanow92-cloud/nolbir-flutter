-- ============================================================================
-- 003_users_and_auth.sql
-- Kullanıcı çekirdek, doğrulama token'ları, genesis log, auth oturumları,
-- MQTT kullanıcı/ACL, çalışan profili.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Ana kullanici bilgilerini tutar
CREATE TABLE IF NOT EXISTS users (
    id SERIAL PRIMARY KEY,
    full_name VARCHAR(100),
    user_name VARCHAR(20) UNIQUE,
    birth_date DATE,
    nationality_country_code SMALLINT,
    email VARCHAR(100) UNIQUE NOT NULL,
    phone_no VARCHAR(20) UNIQUE,
    password_hash VARCHAR(255),
    digital_pin VARCHAR(255),
    provisioning_status SMALLINT DEFAULT 0,
    provisioning_error TEXT,
    gender SMALLINT,
    is_active BOOLEAN DEFAULT true,
    is_private BOOLEAN NOT NULL DEFAULT false,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_users_birth_date_past CHECK (birth_date IS NULL OR birth_date <= CURRENT_DATE),
    CONSTRAINT chk_users_min_age CHECK (birth_date IS NULL OR birth_date <= CURRENT_DATE - INTERVAL '18 years') );
CREATE UNIQUE INDEX IF NOT EXISTS idx_users_email_lower ON users (lower(email));

-- Kayıt öncesi email doğrulama kodu (A1 register içinde açılır).
-- Kullanıcı henüz users'ta yokken email'e kod gönderilir; register'da
-- bu kod doğrulanır ve users + A1 aynı transaction'da oluşturulur.
CREATE TABLE IF NOT EXISTS pending_registrations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email VARCHAR(100) NOT NULL,
    code_hash VARCHAR(64) NOT NULL,
    -- Register formundan gelen diğer alanlar (password_hash dahil) burada
    -- bekletilir; kod doğrulanınca users'a taşınır.
    user_data JSONB NOT NULL,
    expires_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT (CURRENT_TIMESTAMP + INTERVAL '15 minutes'),
    attempts SMALLINT NOT NULL DEFAULT 0,
    verified_at TIMESTAMP WITH TIME ZONE,
    ip_address VARCHAR(64),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_pr_dates CHECK (expires_at > created_at) );
CREATE INDEX IF NOT EXISTS idx_pr_email_pending ON pending_registrations (lower(email)) WHERE verified_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_pr_expiry ON pending_registrations (expires_at) WHERE verified_at IS NULL;

CREATE TABLE IF NOT EXISTS email_verifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    email VARCHAR(100) NOT NULL,
    token_hash VARCHAR(64) NOT NULL UNIQUE,
    expires_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT (CURRENT_TIMESTAMP + INTERVAL '24 hours'),
    verified_at TIMESTAMP WITH TIME ZONE,
    attempts SMALLINT NOT NULL DEFAULT 0,
    last_attempt_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_ev_dates CHECK (expires_at > created_at) );
CREATE INDEX IF NOT EXISTS idx_ev_user_pending ON email_verifications(user_id) WHERE verified_at IS NULL;

CREATE TABLE IF NOT EXISTS phone_verifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    phone_no VARCHAR(20) NOT NULL,
    code_hash VARCHAR(64) NOT NULL,
    expires_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT (CURRENT_TIMESTAMP + INTERVAL '10 minutes'),
    verified_at TIMESTAMP WITH TIME ZONE,
    attempts SMALLINT NOT NULL DEFAULT 0,
    last_attempt_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_pv_user_pending ON phone_verifications(user_id) WHERE verified_at IS NULL;

-- Şifre sıfırlama (forgot password) — 30 dk geçerli, tek kullanım
CREATE TABLE IF NOT EXISTS password_reset_tokens (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    token_hash VARCHAR(64) NOT NULL UNIQUE,
    purpose SMALLINT NOT NULL DEFAULT 0,
    expires_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT (CURRENT_TIMESTAMP + INTERVAL '30 minutes'),
    used_at TIMESTAMP WITH TIME ZONE,
    attempts SMALLINT NOT NULL DEFAULT 0,
    last_attempt_at TIMESTAMP WITH TIME ZONE,
    ip_address VARCHAR(64),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_prt_dates CHECK (expires_at > created_at) );
CREATE INDEX IF NOT EXISTS idx_prt_user_unused ON password_reset_tokens(user_id) WHERE used_at IS NULL;

-- PIN sıfırlama (forgot PIN) — 30 dk geçerli, tek kullanım
CREATE TABLE IF NOT EXISTS pin_reset_tokens (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    token_hash VARCHAR(64) NOT NULL UNIQUE,
    purpose SMALLINT NOT NULL DEFAULT 0,
    expires_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT (CURRENT_TIMESTAMP + INTERVAL '30 minutes'),
    used_at TIMESTAMP WITH TIME ZONE,
    attempts SMALLINT NOT NULL DEFAULT 0,
    last_attempt_at TIMESTAMP WITH TIME ZONE,
    ip_address VARCHAR(64),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_prit_dates CHECK (expires_at > created_at) );
CREATE INDEX IF NOT EXISTS idx_prit_user_unused ON pin_reset_tokens(user_id) WHERE used_at IS NULL;

-- Sistemin ilk Kurucularinin bilgilerini islem loglarini tutar
CREATE TABLE IF NOT EXISTS genesis_audit_log (
    id BIGSERIAL PRIMARY KEY,
    invoked_by_ip VARCHAR(64) NOT NULL,
    cert_fingerprint VARCHAR(128),
    action SMALLINT NOT NULL,
    target_user_id INTEGER REFERENCES users(id),
    modules_added SMALLINT[],
    success BOOLEAN NOT NULL,
    error_detail TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );

-- MQTT kullanicisi bilgilerini temel kullanici ile esitler
CREATE TABLE IF NOT EXISTS mqtt_acl (
    id SERIAL PRIMARY KEY,
    user_id INT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    username VARCHAR(255) NOT NULL,
    topic VARCHAR(255) NOT NULL,
    rw SMALLINT DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT unique_user_topic UNIQUE (user_id, topic) );

-- MQTT kullanicisini tanimlar
CREATE TABLE IF NOT EXISTS mqtt_user (
    id SERIAL PRIMARY KEY,
    username VARCHAR(255) NOT NULL UNIQUE,
    password_hash VARCHAR(255) NOT NULL,
    is_admin BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );

-- Calisanlar tablosu calisma bilgilerini tutar
CREATE TABLE IF NOT EXISTS workers (
    id SERIAL PRIMARY KEY,
    user_id INTEGER UNIQUE NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    worker_name VARCHAR(20),
    is_verified BOOLEAN DEFAULT false,
    rating DECIMAL(3, 2) DEFAULT 5.00 CHECK (rating BETWEEN 0 AND 5),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );

-- Kullanicilarin oturum bilgilerini tutar
CREATE TABLE IF NOT EXISTS auth_sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    token_jti UUID NOT NULL DEFAULT gen_random_uuid(),
    device_info TEXT,
    ip_address VARCHAR(64),
    issued_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    expires_at TIMESTAMP WITH TIME ZONE NOT NULL,
    last_seen_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    is_active BOOLEAN NOT NULL DEFAULT true,
    revoked_at TIMESTAMP WITH TIME ZONE,
    revoked_reason SMALLINT,
    revoked_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT );
CREATE INDEX IF NOT EXISTS idx_auth_sessions_user ON auth_sessions(user_id, is_active);
CREATE INDEX IF NOT EXISTS idx_auth_sessions_jti ON auth_sessions(token_jti) WHERE is_active = true;
CREATE INDEX IF NOT EXISTS idx_auth_sessions_active_window ON auth_sessions(user_id, issued_at, last_seen_at) WHERE is_active = true;
COMMENT ON TABLE auth_sessions IS
 'Her login ile bir satır açılır. Middleware her istekte token_jti''nin is_active=true olduğunu doğrulamalı (JWT tek başına yeterli kimlik kanıtı DEĞİLDİR — DB/Redis''teki oturum durumu esastır).';

-- KULLANICI VERİ MAHREMİYETİ VE ANONİMLEŞTİRME TALEPLERİ (GDPR / KVKK)
CREATE TABLE IF NOT EXISTS gdpr_anonymization_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    request_type SMALLINT NOT NULL DEFAULT 0,
    reason TEXT,
    request_status SMALLINT NOT NULL DEFAULT 0,
    approval_id UUID,
    processed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    anonymized_fields JSONB DEFAULT '[]'::jsonb,
    rejection_reason TEXT,
    processed_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_gdpr_user_status ON gdpr_anonymization_requests (user_id, request_status);
CREATE INDEX IF NOT EXISTS idx_gdpr_approval ON gdpr_anonymization_requests (approval_id);
COMMENT ON TABLE gdpr_anonymization_requests IS
 'GDPR/KVKK Right-to-be-Forgotten request tracking and audit log.';
-- NOT: approval_id FK'si approvals dosyasından sonra 099_post_links.sql'de eklenir.

CREATE TABLE IF NOT EXISTS worker_permission_catalog (
    id SERIAL PRIMARY KEY NOT NULL,
    permission_key SMALLINT UNIQUE NOT NULL,
    screen_key VARCHAR(100) NOT NULL,
    description TEXT NOT NULL,
    required_license_type SMALLINT,
    is_sensitive BOOLEAN NOT NULL DEFAULT false,
    is_default_for_employee BOOLEAN NOT NULL DEFAULT false,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_permission_catalog_app
    ON worker_permission_catalog USING btree (is_active ASC NULLS LAST);

CREATE TABLE IF NOT EXISTS worker_position_permissions (
    id SERIAL PRIMARY KEY NOT NULL,
    position_id INTEGER NOT NULL,
    permission_id INTEGER NOT NULL,
    granted_by_user_id INTEGER,
    is_active BOOLEAN NOT NULL DEFAULT true,
    granted_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    revoked_at TIMESTAMP WITH TIME ZONE,
    revoked_by_user_id INTEGER,
    CONSTRAINT unq_position_permission UNIQUE (position_id, permission_id),
    CONSTRAINT chk_wpp_active_revoke CHECK (is_active = (revoked_at IS NULL)));
CREATE INDEX IF NOT EXISTS idx_wpp_position_active ON worker_position_permissions USING btree
    (position_id ASC NULLS LAST) WHERE is_active = true;

COMMIT;