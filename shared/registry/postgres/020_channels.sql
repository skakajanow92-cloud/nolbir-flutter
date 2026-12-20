-- ============================================================================
-- 020_channels.sql
-- Kanal sistemi: kanal, video, abonelik, playlist, playlist öğeleri.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Kanal (sanal varlık, sahibi gerçek kullanıcı)
CREATE TABLE IF NOT EXISTS channels (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    channel_name VARCHAR(100) NOT NULL,
    channel_handle VARCHAR(50) UNIQUE NOT NULL,
    description TEXT,
    avatar_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    banner_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    country_code SMALLINT,
    subscriber_count INTEGER NOT NULL DEFAULT 0 CHECK (subscriber_count >= 0),
    video_count INTEGER NOT NULL DEFAULT 0 CHECK (video_count >= 0),
    is_active BOOLEAN NOT NULL DEFAULT true,
    is_public BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE UNIQUE INDEX IF NOT EXISTS uq_channel_handle_lower
    ON channels(lower(channel_handle));
CREATE INDEX IF NOT EXISTS idx_channel_owner
    ON channels(owner_user_id, is_active);
CREATE INDEX IF NOT EXISTS idx_channel_public
    ON channels(is_active, is_public, subscriber_count DESC)
    WHERE is_active = true AND is_public = true;

-- Kanal videoları
CREATE TABLE IF NOT EXISTS channel_videos (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    channel_id UUID NOT NULL REFERENCES channels(id) ON DELETE RESTRICT,
    media_asset_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    title VARCHAR(200) NOT NULL,
    description TEXT,
    duration_seconds NUMERIC(10, 2),
    thumbnail_object_key TEXT,
    view_count INTEGER NOT NULL DEFAULT 0 CHECK (view_count >= 0),
    like_count INTEGER NOT NULL DEFAULT 0 CHECK (like_count >= 0),
    dislike_count INTEGER NOT NULL DEFAULT 0 CHECK (dislike_count >= 0),
    comment_count INTEGER NOT NULL DEFAULT 0 CHECK (comment_count >= 0),
    video_status SMALLINT NOT NULL DEFAULT 1,
    published_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_cv_channel
    ON channel_videos(channel_id, video_status, published_at DESC)
    WHERE video_status = 1;
CREATE INDEX IF NOT EXISTS idx_cv_published
    ON channel_videos(video_status, published_at DESC)
    WHERE video_status = 1;
CREATE INDEX IF NOT EXISTS idx_cv_media
    ON channel_videos(media_asset_id);

-- Abonelikler
CREATE TABLE IF NOT EXISTS channel_subscriptions (
    id BIGSERIAL PRIMARY KEY,
    channel_id UUID NOT NULL REFERENCES channels(id) ON DELETE RESTRICT,
    subscriber_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_channel_subscriber UNIQUE (channel_id, subscriber_user_id) );
CREATE INDEX IF NOT EXISTS idx_cs_channel
    ON channel_subscriptions(channel_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_cs_user
    ON channel_subscriptions(subscriber_user_id, created_at DESC);

-- Oynatma listeleri
CREATE TABLE IF NOT EXISTS channel_playlists (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    channel_id UUID NOT NULL REFERENCES channels(id) ON DELETE RESTRICT,
    playlist_name VARCHAR(150) NOT NULL,
    description TEXT,
    playlist_visibility SMALLINT NOT NULL DEFAULT 0,
    item_count INTEGER NOT NULL DEFAULT 0 CHECK (item_count >= 0),
    sort_order SMALLINT NOT NULL DEFAULT 0,
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_cp_channel
    ON channel_playlists(channel_id, is_active, sort_order);

-- Playlist ↔ video (sıralı)
CREATE TABLE IF NOT EXISTS channel_playlist_items (
    id BIGSERIAL PRIMARY KEY,
    playlist_id UUID NOT NULL REFERENCES channel_playlists(id) ON DELETE RESTRICT,
    video_id UUID NOT NULL REFERENCES channel_videos(id) ON DELETE RESTRICT,
    sort_order INTEGER NOT NULL DEFAULT 0,
    added_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_playlist_video UNIQUE (playlist_id, video_id) );
CREATE INDEX IF NOT EXISTS idx_cpi_playlist
    ON channel_playlist_items(playlist_id, sort_order);
CREATE INDEX IF NOT EXISTS idx_cpi_video
    ON channel_playlist_items(video_id);

COMMIT;