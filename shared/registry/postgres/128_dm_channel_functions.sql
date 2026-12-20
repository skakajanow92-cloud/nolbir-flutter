-- ============================================================================
-- 128_dm_channel_functions.sql
-- DM thread açma/gönderme, DM bildirimi, thread son mesaj zamanı,
-- kanal sayaçları, kanal oluşturma, abone ol/çık, kanal videoları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- DM thread aç veya var olanı kullan
CREATE OR REPLACE FUNCTION fn_open_dm_thread( p_user_a_id INTEGER, p_user_b_id INTEGER, p_thread_type SMALLINT,
    p_related_listing_id UUID) RETURNS TABLE (o_thread_id UUID) AS $$ DECLARE v_a INTEGER; v_b INTEGER; v_existing UUID;
    v_new_id UUID; BEGIN IF p_user_a_id = p_user_b_id THEN RAISE EXCEPTION 'Kendinize DM gönderemezsiniz.'; END IF;
    IF p_thread_type NOT IN (0, 1, 2, 3) THEN RAISE EXCEPTION 'Geçersiz thread_type: % (0-3)', p_thread_type; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_user_a_id AND is_active) THEN
        RAISE EXCEPTION 'Gönderen kullanıcı aktif değil: %', p_user_a_id; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_user_b_id AND is_active) THEN
        RAISE EXCEPTION 'Alıcı kullanıcı aktif değil: %', p_user_b_id; END IF;
    v_a := LEAST(p_user_a_id, p_user_b_id); v_b := GREATEST(p_user_a_id, p_user_b_id);
    IF p_thread_type = 1 THEN IF p_related_listing_id IS NULL THEN RAISE EXCEPTION
        'Pazarlık thread için related_listing_id zorunlu.'; END IF; IF NOT EXISTS ( SELECT 1 FROM second_hand_listings
            WHERE id = p_related_listing_id AND seller_user_id IN (p_user_a_id, p_user_b_id) ) THEN
            RAISE EXCEPTION 'Pazarlık taraflarından biri ilan sahibi olmalı.'; END IF;
        IF NOT fn_can_negotiate_listing(p_user_a_id, p_related_listing_id)
           AND NOT fn_can_negotiate_listing(p_user_b_id, p_related_listing_id) THEN RAISE EXCEPTION
           'Bu ilan için pazarlık yetkiniz yok.'; END IF; ELSIF p_thread_type = 2 THEN
        IF NOT fn_user_allows_cold_dm(p_user_b_id) THEN RAISE EXCEPTION 'Alıcı cold DM kabul etmiyor.'; END IF;
        ELSIF p_thread_type = 3 THEN IF NOT fn_are_friends(p_user_a_id, p_user_b_id) THEN
            RAISE EXCEPTION 'Arkadaş olmadığınız birine friend DM gönderemezsiniz.'; END IF; END IF;
    SELECT id INTO v_existing FROM direct_message_threads WHERE user_a_id = v_a AND user_b_id = v_b
    AND thread_type = p_thread_type AND COALESCE(related_listing_id, '00000000-0000-0000-0000-000000000000'::uuid)
        = COALESCE(p_related_listing_id, '00000000-0000-0000-0000-000000000000'::uuid) LIMIT 1;
    IF FOUND THEN o_thread_id := v_existing; RETURN NEXT; RETURN; END IF; INSERT INTO direct_message_threads (
        user_a_id, user_b_id, thread_type, related_listing_id, thread_status ) VALUES (
        v_a, v_b, p_thread_type, p_related_listing_id, 0 ) RETURNING id INTO v_new_id; o_thread_id := v_new_id;
    RETURN NEXT; END; $$ LANGUAGE plpgsql;

-- DM gönder
CREATE OR REPLACE FUNCTION fn_send_dm_message( p_sender_user_id INTEGER, p_recipient_user_id INTEGER, p_thread_type SMALLINT,
    p_message_type SMALLINT, p_message_text TEXT, p_media_asset_id UUID, p_related_listing_id UUID ) RETURNS TABLE
    (o_thread_id UUID, o_message_id UUID) AS $$ DECLARE v_thread_id UUID; v_message_id UUID; v_cold_dm_count INTEGER; BEGIN
    IF p_thread_type = 2 THEN SELECT COUNT(*) INTO v_cold_dm_count FROM direct_messages dm JOIN direct_message_threads t
    ON t.id = dm.thread_id  WHERE dm.sender_user_id = p_sender_user_id AND t.thread_type = 2 AND dm.created_at >= CURRENT_DATE;
        IF v_cold_dm_count >= 5 THEN RAISE EXCEPTION 'Günlük cold DM limiti (5) aşıldı.'; END IF; END IF;
    SELECT fn_open_dm_thread.o_thread_id INTO v_thread_id FROM fn_open_dm_thread( p_sender_user_id, p_recipient_user_id,
    p_thread_type, p_related_listing_id ) AS fn_open_dm_thread(o_thread_id);
    INSERT INTO direct_messages ( thread_id, sender_user_id, message_type, message_text, media_asset_id, expires_at
    ) VALUES ( v_thread_id, p_sender_user_id, p_message_type, p_message_text, p_media_asset_id,
        CASE WHEN p_media_asset_id IS NOT NULL THEN CURRENT_TIMESTAMP + INTERVAL '30 days' ELSE NULL END ) RETURNING id
    INTO v_message_id; o_thread_id := v_thread_id; o_message_id := v_message_id; RETURN NEXT; END; $$ LANGUAGE plpgsql;

-- DM gönderilince thread.last_message_at güncelle
CREATE OR REPLACE FUNCTION fn_touch_dm_thread() RETURNS TRIGGER AS $$ BEGIN UPDATE direct_message_threads
    SET last_message_at = NEW.created_at, updated_at = CURRENT_TIMESTAMP WHERE id = NEW.thread_id;
    RETURN NEW; END; $$ LANGUAGE plpgsql;

-- Yeni DM → alıcıya bildirim
CREATE OR REPLACE FUNCTION fn_emit_dm_notification() RETURNS TRIGGER AS $$ DECLARE c_type_dm CONSTANT SMALLINT := 5;
    v_recipient INTEGER; v_preview TEXT; BEGIN
    SELECT CASE WHEN t.user_a_id = NEW.sender_user_id THEN t.user_b_id ELSE t.user_a_id END INTO v_recipient
    FROM direct_message_threads t WHERE t.id = NEW.thread_id;
    IF v_recipient IS NULL OR v_recipient = NEW.sender_user_id THEN RETURN NEW; END IF;
    v_preview := CASE WHEN NEW.message_type = 0 THEN LEFT(NEW.message_text, 80) ELSE '[' || CASE NEW.message_type
        WHEN 1 THEN 'dosya' WHEN 2 THEN 'resim' WHEN 3 THEN 'video' WHEN 4 THEN 'ses' ELSE 'mesaj' END || ']' END;
    INSERT INTO user_notifications ( recipient_user_id, actor_user_id, notification_type, notification_status,
        thread_id, payload) VALUES ( v_recipient, NEW.sender_user_id, c_type_dm, 0, NEW.thread_id, jsonb_build_object(
            'message_id', NEW.id, 'message_type', NEW.message_type, 'preview', v_preview ) ) ON CONFLICT (
        recipient_user_id, actor_user_id, notification_type,  (COALESCE(post_id, '00000000-0000-0000-0000-000000000000'::uuid)),
        (COALESCE(comment_id, 0)), (COALESCE(thread_id, '00000000-0000-0000-0000-000000000000'::uuid))) WHERE notification_status
        IN (0, 1) DO UPDATE SET notification_status = 0,
        read_at = NULL, payload = EXCLUDED.payload, created_at = CURRENT_TIMESTAMP;
    RETURN NEW; END; $$ LANGUAGE plpgsql;

-- KANAL SAYAÇLARI
CREATE OR REPLACE FUNCTION fn_sync_channel_subscriber_count() RETURNS TRIGGER AS $$ BEGIN
    IF TG_OP = 'INSERT' THEN UPDATE channels SET subscriber_count = subscriber_count + 1, updated_at = CURRENT_TIMESTAMP
        WHERE id = NEW.channel_id; RETURN NEW; ELSIF TG_OP = 'DELETE' THEN UPDATE channels
        SET subscriber_count = GREATEST(subscriber_count - 1, 0), updated_at = CURRENT_TIMESTAMP
        WHERE id = OLD.channel_id; RETURN OLD; END IF; RETURN NULL; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_sync_channel_video_count() RETURNS TRIGGER AS $$ BEGIN IF TG_OP = 'INSERT' THEN
    IF NEW.video_status = 1 THEN UPDATE channels SET video_count = video_count + 1, updated_at = CURRENT_TIMESTAMP
    WHERE id = NEW.channel_id; END IF; RETURN NEW; ELSIF TG_OP = 'UPDATE' THEN IF OLD.video_status <> 1
    AND NEW.video_status = 1 THEN UPDATE channels SET video_count = video_count + 1 WHERE id = NEW.channel_id;
    ELSIF OLD.video_status = 1 AND NEW.video_status <> 1 THEN UPDATE channels SET video_count = GREATEST(video_count - 1, 0)
    WHERE id = NEW.channel_id; END IF; RETURN NEW; ELSIF TG_OP = 'DELETE' THEN IF OLD.video_status = 1 THEN
    UPDATE channels SET video_count = GREATEST(video_count - 1, 0) WHERE id = OLD.channel_id; END IF;
    RETURN OLD; END IF; RETURN NULL; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_sync_playlist_item_count() RETURNS TRIGGER AS $$ BEGIN IF TG_OP = 'INSERT' THEN
    UPDATE channel_playlists SET item_count = item_count + 1, updated_at = CURRENT_TIMESTAMP WHERE id = NEW.playlist_id;
        RETURN NEW; ELSIF TG_OP = 'DELETE' THEN UPDATE channel_playlists SET item_count = GREATEST(item_count - 1, 0),
        updated_at = CURRENT_TIMESTAMP WHERE id = OLD.playlist_id; RETURN OLD;
    END IF; RETURN NULL; END; $$ LANGUAGE plpgsql;

-- Abone olunca kanal sahibine bildirim
CREATE OR REPLACE FUNCTION fn_emit_channel_subscription_notification() RETURNS TRIGGER AS $$ DECLARE
    c_type_sub CONSTANT SMALLINT := 7;
    v_owner_id INTEGER; BEGIN SELECT owner_user_id INTO v_owner_id FROM channels WHERE id = NEW.channel_id;
    IF v_owner_id IS NULL OR v_owner_id = NEW.subscriber_user_id THEN
        RETURN NEW;
    END IF; INSERT INTO user_notifications ( recipient_user_id, actor_user_id, notification_type, notification_status, payload
    ) VALUES ( v_owner_id, NEW.subscriber_user_id, c_type_sub, 0, jsonb_build_object('channel_id', NEW.channel_id,
    'subscription_id', NEW.id) ) ON CONFLICT DO NOTHING; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- Kanal oluştur
CREATE OR REPLACE FUNCTION fn_create_channel( p_owner_user_id INTEGER, p_channel_name VARCHAR(100), p_channel_handle VARCHAR(50),
    p_description TEXT DEFAULT NULL, p_country_code SMALLINT DEFAULT NULL ) RETURNS UUID AS $$ DECLARE
    v_channel_id UUID; BEGIN IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_owner_user_id AND is_active) THEN
        RAISE EXCEPTION 'Kullanıcı aktif değil: %', p_owner_user_id; END IF;
    IF COALESCE(btrim(p_channel_name), '') = '' THEN RAISE EXCEPTION 'Kanal adı zorunlu.'; END IF;
    IF COALESCE(btrim(p_channel_handle), '') = '' THEN RAISE EXCEPTION 'Kanal handle zorunlu.'; END IF;
    IF p_channel_handle !~ '^[a-zA-Z0-9_-]{3,50}$' THEN RAISE EXCEPTION 'Geçersiz handle formatı (3-50 karakter, harf/rakam/_/-)'; END IF;
    IF EXISTS (SELECT 1 FROM channels WHERE lower(channel_handle) = lower(p_channel_handle)) THEN
        RAISE EXCEPTION 'Bu handle zaten kullanılıyor: @%', p_channel_handle; END IF;
    INSERT INTO channels ( owner_user_id, channel_name, channel_handle, description, country_code ) VALUES (
        p_owner_user_id, p_channel_name, p_channel_handle, p_description, p_country_code ) RETURNING id INTO v_channel_id;
    RETURN v_channel_id; END; $$ LANGUAGE plpgsql;

-- Abone ol
CREATE OR REPLACE FUNCTION fn_subscribe_channel( p_user_id INTEGER, p_channel_id UUID ) RETURNS BOOLEAN AS $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_user_id AND is_active) THEN
        RAISE EXCEPTION 'Kullanıcı aktif değil: %', p_user_id; END IF;
    IF NOT EXISTS (SELECT 1 FROM channels WHERE id = p_channel_id AND is_active) THEN
        RAISE EXCEPTION 'Kanal bulunamadı veya aktif değil: %', p_channel_id; END IF;
    INSERT INTO channel_subscriptions (channel_id, subscriber_user_id) VALUES (p_channel_id, p_user_id)
    ON CONFLICT (channel_id, subscriber_user_id) DO NOTHING; RETURN FOUND; END; $$ LANGUAGE plpgsql;

-- Abonelikten çık
CREATE OR REPLACE FUNCTION fn_unsubscribe_channel( p_user_id INTEGER, p_channel_id UUID ) RETURNS BOOLEAN AS $$ DECLARE
    v_deleted INTEGER; BEGIN DELETE FROM channel_subscriptions
    WHERE channel_id = p_channel_id AND subscriber_user_id = p_user_id;
    GET DIAGNOSTICS v_deleted = ROW_COUNT; RETURN v_deleted > 0; END; $$ LANGUAGE plpgsql;

-- Kanal video view sayacı
CREATE OR REPLACE FUNCTION fn_increment_channel_video_view( p_video_id UUID ) RETURNS INTEGER AS $$ DECLARE
    v_new_count INTEGER; BEGIN UPDATE channel_videos SET view_count = view_count + 1
    WHERE id = p_video_id AND video_status = 1 RETURNING view_count INTO v_new_count;
    RETURN COALESCE(v_new_count, 0); END; $$ LANGUAGE plpgsql;

COMMIT;