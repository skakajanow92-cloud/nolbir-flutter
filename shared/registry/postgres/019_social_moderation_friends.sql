-- ============================================================================
-- 019_social_moderation_friends.sql
-- Sosyal medya moderasyonu (şikayet, eylem, ban) ve arkadaşlık/swipe sistemi.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Sosyal medya içerik şikayetleri
CREATE TABLE IF NOT EXISTS content_reports (
    id BIGSERIAL PRIMARY KEY,
    reporter_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    target_type SMALLINT NOT NULL,
    target_id TEXT NOT NULL,
    reason_code SMALLINT NOT NULL,
    reason_description TEXT,
    report_status SMALLINT NOT NULL DEFAULT 0,
    reviewed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    reviewed_at TIMESTAMP WITH TIME ZONE,
    moderation_action_id BIGINT,
    evidence_media_ids UUID[] DEFAULT '{}',
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_report_reporter_target UNIQUE (reporter_user_id, target_type, target_id) );
CREATE INDEX IF NOT EXISTS idx_report_status
    ON content_reports(report_status, created_at DESC)
    WHERE report_status = 0;
CREATE INDEX IF NOT EXISTS idx_report_target
    ON content_reports(target_type, target_id);
CREATE INDEX IF NOT EXISTS idx_report_reporter
    ON content_reports(reporter_user_id, created_at DESC);

-- Moderatör eylemleri (audit log)
CREATE TABLE IF NOT EXISTS moderation_actions (
    id BIGSERIAL PRIMARY KEY,
    moderator_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    action_type SMALLINT NOT NULL,
    target_type SMALLINT,
    target_id TEXT,
    report_id BIGINT REFERENCES content_reports(id) ON DELETE RESTRICT,
    reason TEXT,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_action_moderator
    ON moderation_actions(moderator_user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_action_target
    ON moderation_actions(target_type, target_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_action_type
    ON moderation_actions(action_type, created_at DESC);

-- Circular FK: content_reports → moderation_actions
DO $$ BEGIN IF NOT EXISTS ( SELECT 1 FROM pg_constraint WHERE conname = 'fk_report_moderation_action'
    ) THEN ALTER TABLE content_reports ADD CONSTRAINT fk_report_moderation_action
    FOREIGN KEY (moderation_action_id) REFERENCES moderation_actions(id) ON DELETE RESTRICT; END IF; END $$;

-- Kullanıcı banları
CREATE TABLE IF NOT EXISTS user_bans (
    id BIGSERIAL PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    moderator_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    ban_type SMALLINT NOT NULL DEFAULT 0,
    ban_status SMALLINT NOT NULL DEFAULT 0,
    reason TEXT NOT NULL,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    banned_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    expires_at TIMESTAMP WITH TIME ZONE,
    revoked_at TIMESTAMP WITH TIME ZONE,
    revoked_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    revocation_reason TEXT,
    CONSTRAINT chk_ban_expiry CHECK (
        (ban_type = 0 AND expires_at IS NOT NULL AND expires_at > banned_at) OR
        (ban_type = 1 AND expires_at IS NULL) ),
    CONSTRAINT chk_ban_revoked CHECK (
        (ban_status = 2 AND revoked_at IS NOT NULL) OR
        (ban_status <> 2 AND revoked_at IS NULL) ) );
CREATE INDEX IF NOT EXISTS idx_ban_user_active
    ON user_bans(user_id, banned_at DESC)
    WHERE ban_status = 0;
CREATE UNIQUE INDEX IF NOT EXISTS uq_ban_active_user
    ON user_bans(user_id) WHERE ban_status = 0;

-- Swipe kayıtları (like / pass)
CREATE TABLE IF NOT EXISTS friendship_swipes (
    id BIGSERIAL PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    target_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    action SMALLINT NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_swipe_distinct_users CHECK (user_id <> target_user_id),
    CONSTRAINT uq_swipe_pair UNIQUE (user_id, target_user_id) );
CREATE INDEX IF NOT EXISTS idx_swipe_user
    ON friendship_swipes(user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_swipe_target
    ON friendship_swipes(target_user_id, action) WHERE action = 0;
CREATE INDEX IF NOT EXISTS idx_swipe_lookup
    ON friendship_swipes(user_id, target_user_id, action);

-- Aktif arkadaşlıklar (karşılıklı like sonucu)
CREATE TABLE IF NOT EXISTS friendships (
    id BIGSERIAL PRIMARY KEY,
    user_a_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    user_b_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    status SMALLINT NOT NULL DEFAULT 0,
    matched_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    ended_at TIMESTAMP WITH TIME ZONE,
    ended_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    CONSTRAINT chk_friend_pair CHECK (user_a_id < user_b_id),
    CONSTRAINT uq_friend_pair UNIQUE (user_a_id, user_b_id) );
CREATE INDEX IF NOT EXISTS idx_friend_user_a
    ON friendships(user_a_id, status) WHERE status = 0;
CREATE INDEX IF NOT EXISTS idx_friend_user_b
    ON friendships(user_b_id, status) WHERE status = 0;

COMMIT;