-- ============================================================================
-- 014_notifications_complaints.sql
-- Sistem geneli şikayetler, bildirim kampanyaları, bildirim teslimatları,
-- kullanıcı bazlı olay bildirimleri.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Sistem icerisindeki tum sikayet bilgilerini tutar
CREATE TABLE IF NOT EXISTS complaints (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    reporter_root_id INT NOT NULL REFERENCES users(id),
    target_root_id INTEGER REFERENCES users(id),
    escalated_to_system BOOLEAN DEFAULT false,
    escalated_at TIMESTAMP WITH TIME ZONE,
    evidence_media_ids UUID[],
    reporter_role SMALLINT NOT NULL,
    target_role SMALLINT NOT NULL,
    reason_category SMALLINT NOT NULL,
    description TEXT NOT NULL,
    complaint_status SMALLINT NOT NULL DEFAULT 0,
    ai_analysis JSONB,
    admin_note TEXT,
    resolved_at TIMESTAMP WITH TIME ZONE,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_complaints_ai_analysis_gin ON complaints USING gin (ai_analysis);

-- Sistem icerisindeki tum bildirim kampanya bilgileri
CREATE TABLE IF NOT EXISTS notification_campaigns (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sender_type SMALLINT NOT NULL,
    sender_worker_id INTEGER REFERENCES users(id),
    target_scope SMALLINT NOT NULL,
    target_institution_id INTEGER REFERENCES institutions(id),
    target_user_ids INTEGER[],
    target_age_min SMALLINT,
    target_age_max SMALLINT,
    target_nationality_codes SMALLINT[],
    notification_campaign_severity SMALLINT NOT NULL DEFAULT 0,
    notification_campaign_title TEXT NOT NULL,
    notification_campaign_message TEXT NOT NULL,
    metadata JSONB,
    recipient_count INTEGER DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_notification_campaigns_metadata_gin ON notification_campaigns USING gin (metadata);

-- Bildirimlerin okunma bilgileri
CREATE TABLE IF NOT EXISTS notification_deliveries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campaign_id UUID NOT NULL REFERENCES notification_campaigns(id) ON DELETE RESTRICT,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    is_read BOOLEAN NOT NULL DEFAULT false,
    read_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT unq_notif_delivery UNIQUE (campaign_id, user_id) );

-- Kullanıcı bazlı olay bildirimleri (like, comment, follow, dm)
CREATE TABLE IF NOT EXISTS user_notifications (
    id BIGSERIAL PRIMARY KEY,
    recipient_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    actor_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    notification_type SMALLINT NOT NULL,
    notification_status SMALLINT NOT NULL DEFAULT 0,
    post_id UUID,
    comment_id BIGINT,
    thread_id UUID,
    payload JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    read_at TIMESTAMP WITH TIME ZONE,
    archived_at TIMESTAMP WITH TIME ZONE,
    CONSTRAINT chk_notif_recipient_actor CHECK (actor_user_id IS NULL OR recipient_user_id <> actor_user_id),
    CONSTRAINT chk_notif_read_status CHECK (
        (notification_status = 0 AND read_at IS NULL) OR
        (notification_status = 1 AND read_at IS NOT NULL) OR
        (notification_status = 2)
    ) );
CREATE INDEX IF NOT EXISTS idx_notif_recipient_unread
    ON user_notifications(recipient_user_id, created_at DESC)
    WHERE notification_status = 0;
CREATE INDEX IF NOT EXISTS idx_notif_recipient_all
    ON user_notifications(recipient_user_id, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS uq_notif_dedup
    ON user_notifications(recipient_user_id, actor_user_id, notification_type,
                          (COALESCE(post_id, '00000000-0000-0000-0000-000000000000'::uuid)),
                          (COALESCE(comment_id, 0)),
                          (COALESCE(thread_id, '00000000-0000-0000-0000-000000000000'::uuid)))
    WHERE notification_status IN (0, 1);

COMMIT;