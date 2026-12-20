-- ============================================================================
-- 126_social_functions.sql
-- Sosyal medya: post etkileşim sayaçları, bildirimler, takip, story,
-- galeri slot limiti, profil fotoğrafı tekilliği ve doğrulama kuyruğu.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Kullanıcı A, B'yi takip ediyor mu?
CREATE OR REPLACE FUNCTION fn_is_following(p_follower_id INTEGER, p_following_id INTEGER) RETURNS BOOLEAN AS $$
    SELECT EXISTS ( SELECT 1 FROM user_follows WHERE follower_id = p_follower_id AND following_id = p_following_id
    AND follow_status = 0 ); $$ LANGUAGE sql STABLE;

-- POST ETKİLEŞİM SAYAÇLARI
CREATE OR REPLACE FUNCTION fn_increment_post_like_count() RETURNS TRIGGER AS $$ BEGIN
    IF TG_OP = 'INSERT' THEN UPDATE social_posts SET like_count = like_count + 1, updated_at = CURRENT_TIMESTAMP
        WHERE id = NEW.post_id; RETURN NEW; ELSIF TG_OP = 'DELETE' THEN
        UPDATE social_posts SET like_count = GREATEST(like_count - 1, 0), updated_at = CURRENT_TIMESTAMP WHERE id = OLD.post_id;
        RETURN OLD; END IF; RETURN NULL; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_sync_post_comment_count() RETURNS TRIGGER AS $$ BEGIN IF TG_OP = 'INSERT' THEN
    IF NEW.comment_status = 0 THEN UPDATE social_posts SET comment_count = comment_count + 1, updated_at = CURRENT_TIMESTAMP
        WHERE id = NEW.post_id; END IF; RETURN NEW; ELSIF TG_OP = 'UPDATE' THEN
        IF OLD.comment_status = 0 AND NEW.comment_status <> 0 THEN UPDATE social_posts
            SET comment_count = GREATEST(comment_count - 1, 0), updated_at = CURRENT_TIMESTAMP
            WHERE id = NEW.post_id; ELSIF OLD.comment_status <> 0 AND NEW.comment_status = 0 THEN
            UPDATE social_posts SET comment_count = comment_count + 1, updated_at = CURRENT_TIMESTAMP
            WHERE id = NEW.post_id; END IF; RETURN NEW; ELSIF TG_OP = 'DELETE' THEN
        IF OLD.comment_status = 0 THEN UPDATE social_posts
            SET comment_count = GREATEST(comment_count - 1, 0), updated_at = CURRENT_TIMESTAMP
            WHERE id = OLD.post_id; END IF; RETURN OLD; END IF; RETURN NULL; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_increment_post_view_count() RETURNS TRIGGER AS $$ BEGIN
    UPDATE social_posts SET view_count = view_count + 1 WHERE id = NEW.post_id; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- KULLANICI BİLDİRİMLERİ
CREATE OR REPLACE FUNCTION fn_emit_follow_notification() RETURNS TRIGGER AS $$ DECLARE
    c_type_follow CONSTANT SMALLINT := 0; BEGIN
    IF NEW.follow_status <> 0 THEN RETURN NEW; END IF;
    IF TG_OP = 'UPDATE' AND OLD.follow_status = 0 THEN RETURN NEW; END IF;
    INSERT INTO user_notifications ( recipient_user_id, actor_user_id, notification_type, notification_status, payload
    ) VALUES ( NEW.following_id, NEW.follower_id, c_type_follow, 0,
        jsonb_build_object('follow_id', NEW.id)) ON CONFLICT DO NOTHING;
    RETURN NEW; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_emit_like_notification() RETURNS TRIGGER AS $$ DECLARE
    c_type_like CONSTANT SMALLINT := 1; v_post_owner INTEGER; BEGIN
    SELECT author_user_id INTO v_post_owner FROM social_posts WHERE id = NEW.post_id;
    IF v_post_owner IS NULL OR v_post_owner = NEW.user_id THEN
        RETURN NEW; END IF;
    INSERT INTO user_notifications ( recipient_user_id, actor_user_id, notification_type, notification_status,
        post_id, payload ) VALUES ( v_post_owner, NEW.user_id, c_type_like, 0, NEW.post_id,
        jsonb_build_object('like_id', NEW.id) ) ON CONFLICT DO NOTHING; RETURN NEW; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_emit_comment_notification() RETURNS TRIGGER AS $$ DECLARE
    c_type_comment CONSTANT SMALLINT := 2; c_type_reply   CONSTANT SMALLINT := 3; v_post_owner INTEGER;
    v_parent_owner INTEGER; v_preview TEXT; BEGIN IF NEW.comment_status <> 0 THEN RETURN NEW; END IF;
    SELECT author_user_id INTO v_post_owner FROM social_posts WHERE id = NEW.post_id;
    v_preview := LEFT(NEW.comment_text, 120);
    IF v_post_owner IS NOT NULL AND v_post_owner <> NEW.user_id THEN INSERT INTO user_notifications (
            recipient_user_id, actor_user_id, notification_type, notification_status,
            post_id, comment_id, payload ) VALUES ( v_post_owner, NEW.user_id, c_type_comment, 0,
            NEW.post_id, NEW.id, jsonb_build_object('preview', v_preview)) ON CONFLICT DO NOTHING; END IF;
    IF NEW.parent_comment_id IS NOT NULL THEN SELECT user_id INTO v_parent_owner
        FROM social_post_comments WHERE id = NEW.parent_comment_id;
        IF v_parent_owner IS NOT NULL AND v_parent_owner <> NEW.user_id AND v_parent_owner <> COALESCE(v_post_owner, -1) THEN
            INSERT INTO user_notifications ( recipient_user_id, actor_user_id, notification_type, notification_status,
            post_id, comment_id, payload ) VALUES ( v_parent_owner, NEW.user_id, c_type_reply, 0,
            NEW.post_id, NEW.id, jsonb_build_object('preview', v_preview)) ON CONFLICT DO NOTHING; END IF;
    END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- Profil fotoğrafı tekilliği
CREATE OR REPLACE FUNCTION fn_enforce_single_profile_photo() RETURNS TRIGGER AS $$ BEGIN
    IF NEW.category = 23 AND NEW.media_status = 1 THEN
        UPDATE media_assets SET media_status = 3, deleted_at = CURRENT_TIMESTAMP,
            purge_after = CURRENT_TIMESTAMP + INTERVAL '30 days',
            updated_at = CURRENT_TIMESTAMP WHERE owner_user_id = NEW.owner_user_id AND category = 23 AND id <> NEW.id
        AND media_status IN (0, 1); END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- Profil fotoğrafı ACTIVE olunca doğrulama kaydı aç
CREATE OR REPLACE FUNCTION fn_enqueue_profile_photo_verification() RETURNS TRIGGER AS $$ DECLARE v_id_doc UUID; BEGIN
    IF NEW.category = 23 AND NEW.media_status = 1 THEN
        SELECT id INTO v_id_doc FROM user_country_documents WHERE user_id = NEW.owner_user_id AND verification_status = 1
            AND document_type IN (0, 2)
        ORDER BY reviewed_at DESC NULLS LAST LIMIT 1; INSERT INTO user_profile_photo_verifications
            (user_id, profile_media_id, identity_document_id, verification_status)
        VALUES (NEW.owner_user_id, NEW.id, v_id_doc, 0)
        ON CONFLICT (user_id, profile_media_id) DO NOTHING; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- Galeri slot limiti (max 10)
CREATE OR REPLACE FUNCTION fn_check_gallery_slot_limit() RETURNS TRIGGER AS $$ DECLARE
    c_max_slots CONSTANT INTEGER := 10; v_count INTEGER; BEGIN
    SELECT COUNT(*) INTO v_count FROM user_gallery_photos WHERE user_id = NEW.user_id
      AND slot_status = 0 AND id <> COALESCE(NEW.id, '00000000-0000-0000-0000-000000000000'::uuid);
    IF NEW.slot_status = 0 AND v_count >= c_max_slots THEN RAISE EXCEPTION
        'Galeri slot limiti aşıldı: en fazla 10 foto. Önce bir slot boşaltın (slot_status = 2) veya değiştirin.'; END IF;
    RETURN NEW; END; $$ LANGUAGE plpgsql;

-- Story view sayacı
CREATE OR REPLACE FUNCTION fn_increment_story_view_count() RETURNS TRIGGER AS $$ BEGIN UPDATE social_stories
    SET view_count = view_count + 1 WHERE id = NEW.story_id; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- Süresi dolmuş story'leri EXPIRED yapar
CREATE OR REPLACE FUNCTION fn_expire_social_stories(p_batch_size INTEGER DEFAULT 500) RETURNS INTEGER AS $$ DECLARE
    v_count INTEGER; BEGIN WITH expired AS ( SELECT id FROM social_stories WHERE story_status = 0
        AND expires_at <= CURRENT_TIMESTAMP ORDER BY expires_at LIMIT p_batch_size FOR UPDATE SKIP LOCKED )
    UPDATE social_stories s SET story_status = 1,
        deleted_at = CURRENT_TIMESTAMP FROM expired WHERE s.id = expired.id; GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count; END; $$ LANGUAGE plpgsql;

COMMIT;