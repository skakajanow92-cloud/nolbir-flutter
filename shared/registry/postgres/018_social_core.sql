-- ============================================================================
-- 018_social_core.sql
-- Sosyal medya çekirdek: post, story, galeri, takip, like, comment, view.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Sosyal post (reel veya fotoğraf)
CREATE TABLE IF NOT EXISTS social_posts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    author_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    post_type SMALLINT NOT NULL,
    caption TEXT,
    visibility SMALLINT NOT NULL DEFAULT 0,
    post_status SMALLINT NOT NULL DEFAULT 1,
    location_name VARCHAR(150),
    location_lat DECIMAL(9, 6),
    location_lng DECIMAL(9, 6),
    like_count INTEGER NOT NULL DEFAULT 0 CHECK (like_count >= 0),
    comment_count INTEGER NOT NULL DEFAULT 0 CHECK (comment_count >= 0),
    share_count INTEGER NOT NULL DEFAULT 0 CHECK (share_count >= 0),
    view_count INTEGER NOT NULL DEFAULT 0 CHECK (view_count >= 0),
    expires_at TIMESTAMP WITH TIME ZONE,
    deleted_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_social_posts_author ON social_posts(author_user_id, post_status);
CREATE INDEX IF NOT EXISTS idx_social_posts_feed ON social_posts(post_status, visibility, created_at DESC)
    WHERE post_status = 1;
CREATE INDEX IF NOT EXISTS idx_social_posts_expiry ON social_posts(expires_at)
    WHERE expires_at IS NOT NULL AND post_status = 1;

-- Post ↔ medya bağlantısı
CREATE TABLE IF NOT EXISTS social_post_media (
    post_id UUID NOT NULL REFERENCES social_posts(id) ON DELETE RESTRICT,
    media_asset_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    media_role SMALLINT NOT NULL DEFAULT 0,
    sort_order SMALLINT NOT NULL DEFAULT 0,
    PRIMARY KEY (post_id, media_asset_id) );
CREATE INDEX IF NOT EXISTS idx_social_post_media_asset ON social_post_media(media_asset_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_social_post_main
    ON social_post_media(post_id) WHERE media_role = 0;

-- Hikaye (24 saat geçici)
CREATE TABLE IF NOT EXISTS social_stories (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    author_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    media_asset_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    caption TEXT,
    story_status SMALLINT NOT NULL DEFAULT 0,
    view_count INTEGER NOT NULL DEFAULT 0 CHECK (view_count >= 0),
    expires_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT (CURRENT_TIMESTAMP + INTERVAL '24 hours'),
    deleted_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_story_expires CHECK (expires_at > created_at) );
CREATE INDEX IF NOT EXISTS idx_social_stories_author ON social_stories(author_user_id, story_status);
CREATE INDEX IF NOT EXISTS idx_social_stories_expiry ON social_stories(expires_at)
    WHERE story_status = 0;

-- Story görüntüleme kaydı
CREATE TABLE IF NOT EXISTS social_story_views (
    story_id UUID NOT NULL REFERENCES social_stories(id) ON DELETE RESTRICT,
    viewer_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    viewed_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (story_id, viewer_user_id) );

-- Kullanıcının 10 foto galerisi
CREATE TABLE IF NOT EXISTS user_gallery_photos (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    media_asset_id UUID NOT NULL REFERENCES media_assets(id) ON DELETE RESTRICT,
    slot_no SMALLINT NOT NULL CHECK (slot_no BETWEEN 1 AND 10),
    slot_status SMALLINT NOT NULL DEFAULT 0,
    caption VARCHAR(100),
    is_primary BOOLEAN NOT NULL DEFAULT false,
    sort_order SMALLINT NOT NULL DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_gallery_user_slot UNIQUE (user_id, slot_no),
    CONSTRAINT uq_gallery_media UNIQUE (media_asset_id) );
CREATE INDEX IF NOT EXISTS idx_gallery_user_active
    ON user_gallery_photos(user_id, slot_status, sort_order)
    WHERE slot_status = 0;
CREATE UNIQUE INDEX IF NOT EXISTS uq_gallery_primary
    ON user_gallery_photos(user_id) WHERE is_primary AND slot_status = 0;

-- Kullanıcı takip sistemi
CREATE TABLE IF NOT EXISTS user_follows (
    id BIGSERIAL PRIMARY KEY,
    follower_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    following_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    follow_status SMALLINT NOT NULL DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_follow_distinct_users CHECK (follower_id <> following_id),
    CONSTRAINT uq_follow_pair UNIQUE (follower_id, following_id) );
CREATE INDEX IF NOT EXISTS idx_follow_following
    ON user_follows(following_id, follow_status) WHERE follow_status = 0;
CREATE INDEX IF NOT EXISTS idx_follow_follower
    ON user_follows(follower_id, follow_status) WHERE follow_status = 0;

-- Post beğenileri
CREATE TABLE IF NOT EXISTS social_post_likes (
    id BIGSERIAL PRIMARY KEY,
    post_id UUID NOT NULL REFERENCES social_posts(id) ON DELETE RESTRICT,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_like_post_user UNIQUE (post_id, user_id) );
CREATE INDEX IF NOT EXISTS idx_like_post
    ON social_post_likes(post_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_like_user
    ON social_post_likes(user_id, created_at DESC);

-- Post yorumları
CREATE TABLE IF NOT EXISTS social_post_comments (
    id BIGSERIAL PRIMARY KEY,
    post_id UUID NOT NULL REFERENCES social_posts(id) ON DELETE RESTRICT,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    parent_comment_id BIGINT REFERENCES social_post_comments(id) ON DELETE RESTRICT,
    comment_text TEXT NOT NULL,
    comment_status SMALLINT NOT NULL DEFAULT 0,
    like_count INTEGER NOT NULL DEFAULT 0 CHECK (like_count >= 0),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    deleted_at TIMESTAMP WITH TIME ZONE );
CREATE INDEX IF NOT EXISTS idx_comment_post
    ON social_post_comments(post_id, created_at DESC)
    WHERE comment_status = 0;
CREATE INDEX IF NOT EXISTS idx_comment_user
    ON social_post_comments(user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_comment_parent
    ON social_post_comments(parent_comment_id, created_at ASC)
    WHERE parent_comment_id IS NOT NULL;

-- Post görüntülemeleri
CREATE TABLE IF NOT EXISTS social_post_views (
    id BIGSERIAL PRIMARY KEY,
    post_id UUID NOT NULL REFERENCES social_posts(id) ON DELETE RESTRICT,
    user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    viewer_fingerprint VARCHAR(64),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_view_identified CHECK (user_id IS NOT NULL OR viewer_fingerprint IS NOT NULL) );
CREATE UNIQUE INDEX IF NOT EXISTS uq_view_post_user
    ON social_post_views(post_id, user_id)
    WHERE user_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_view_post_fingerprint
    ON social_post_views(post_id, viewer_fingerprint)
    WHERE viewer_fingerprint IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_view_post ON social_post_views(post_id);

COMMIT;