-- ============================================================================
-- 021_direct_messages.sql
-- Doğrudan mesajlaşma: thread ve mesajlar.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- DM thread (iki kullanıcı arası, tür bazlı)
CREATE TABLE IF NOT EXISTS direct_message_threads (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_a_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    user_b_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    thread_type SMALLINT NOT NULL DEFAULT 0,
    related_listing_id UUID,
    thread_status SMALLINT NOT NULL DEFAULT 0,
    last_message_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_dm_thread_distinct_users CHECK (user_a_id <> user_b_id),
    CONSTRAINT chk_dm_thread_listing CHECK (
        (thread_type = 1 AND related_listing_id IS NOT NULL) OR
        (thread_type <> 1 AND related_listing_id IS NULL) ) );
CREATE INDEX IF NOT EXISTS idx_dm_threads_user_a
    ON direct_message_threads(user_a_id, last_message_at DESC NULLS LAST);
CREATE INDEX IF NOT EXISTS idx_dm_threads_user_b
    ON direct_message_threads(user_b_id, last_message_at DESC NULLS LAST);
CREATE INDEX IF NOT EXISTS idx_dm_threads_listing
    ON direct_message_threads(related_listing_id) WHERE related_listing_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_dm_thread_pair
    ON direct_message_threads ( LEAST(user_a_id, user_b_id), GREATEST(user_a_id, user_b_id),
        thread_type, COALESCE(related_listing_id, '00000000-0000-0000-0000-000000000000'::uuid));
-- NOT: related_listing_id FK'si second_hand_listings (022) geldikten sonra 099_post_links.sql'de eklenir.

-- DM mesaj
CREATE TABLE IF NOT EXISTS direct_messages (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    thread_id UUID NOT NULL REFERENCES direct_message_threads(id) ON DELETE RESTRICT,
    sender_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    message_type SMALLINT NOT NULL DEFAULT 0,
    message_text TEXT,
    media_asset_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    is_read BOOLEAN NOT NULL DEFAULT false,
    read_at TIMESTAMP WITH TIME ZONE,
    expires_at TIMESTAMP WITH TIME ZONE,
    deleted_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_dm_message_content CHECK (
        (message_type = 0 AND message_text IS NOT NULL AND media_asset_id IS NULL) OR
        (message_type <> 0 AND media_asset_id IS NOT NULL) ) );
CREATE INDEX IF NOT EXISTS idx_dm_messages_thread ON direct_messages(thread_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_dm_messages_sender ON direct_messages(sender_user_id);

COMMIT;