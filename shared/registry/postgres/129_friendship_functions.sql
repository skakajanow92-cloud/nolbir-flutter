-- ============================================================================
-- 129_friendship_functions.sql
-- Arkadaşlık/swipe işlemleri, karşılıklı beğeni eşleşmesi, arkadaşlık bitirme,
-- cold DM izni, pazarlık yetkisi kontrolü.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Cold DM izni
CREATE OR REPLACE FUNCTION fn_user_allows_cold_dm(p_user_id INTEGER) RETURNS BOOLEAN AS $$ BEGIN
    RETURN EXISTS (SELECT 1 FROM users WHERE id = p_user_id AND is_active); END; $$ LANGUAGE plpgsql STABLE;

-- Arkadaşlık kontrolü
CREATE OR REPLACE FUNCTION fn_are_friends(p_user_a_id INTEGER, p_user_b_id INTEGER) RETURNS BOOLEAN AS $$ BEGIN
    IF p_user_a_id = p_user_b_id THEN RETURN FALSE; END IF; RETURN EXISTS ( SELECT 1 FROM friendships
        WHERE user_a_id = LEAST(p_user_a_id, p_user_b_id) AND user_b_id = GREATEST(p_user_a_id, p_user_b_id)
        AND status = 0 ); END; $$ LANGUAGE plpgsql STABLE;

-- Pazarlık yetkisi
CREATE OR REPLACE FUNCTION fn_can_negotiate_listing(p_user_id INTEGER, p_listing_id UUID) RETURNS BOOLEAN AS $$ DECLARE
    v_seller_id INTEGER; v_status SMALLINT; BEGIN SELECT seller_user_id, listing_status INTO v_seller_id, v_status
    FROM second_hand_listings WHERE id = p_listing_id AND deleted_at IS NULL; IF NOT FOUND THEN RETURN FALSE;
    END IF; IF v_seller_id = p_user_id THEN RETURN FALSE; END IF; RETURN v_status = 1; END; $$ LANGUAGE plpgsql STABLE;

-- Swipe sonrası karşılıklı like kontrolü → friendship oluştur (trigger)
CREATE OR REPLACE FUNCTION fn_process_friendship_swipe() RETURNS TRIGGER AS $$ DECLARE v_reverse_action SMALLINT; v_a INTEGER;
    v_b INTEGER; v_existing_friendship BIGINT; BEGIN
    IF NEW.action <> 0 THEN RETURN NEW; END IF;
    SELECT action INTO v_reverse_action FROM friendship_swipes
    WHERE user_id = NEW.target_user_id AND target_user_id = NEW.user_id
    LIMIT 1; IF v_reverse_action IS NULL OR v_reverse_action <> 0 THEN  RETURN NEW; END IF;
    v_a := LEAST(NEW.user_id, NEW.target_user_id); v_b := GREATEST(NEW.user_id, NEW.target_user_id);
    SELECT id INTO v_existing_friendship FROM friendships WHERE user_a_id = v_a AND user_b_id = v_b LIMIT 1; IF FOUND THEN
        UPDATE friendships SET status = 0, matched_at = CURRENT_TIMESTAMP, ended_at = NULL, ended_by_user_id = NULL
        WHERE id = v_existing_friendship AND status <> 0; RETURN NEW; END IF;
    INSERT INTO friendships (user_a_id, user_b_id, status, matched_at)
    VALUES (v_a, v_b, 0, CURRENT_TIMESTAMP); RETURN NEW; END; $$ LANGUAGE plpgsql;

-- Friendship oluşunca bildirim gönder (her iki tarafa)
CREATE OR REPLACE FUNCTION fn_emit_friend_match_notification() RETURNS TRIGGER AS $$ DECLARE
    c_type_friend_match CONSTANT SMALLINT := 6; BEGIN IF NEW.status <> 0 THEN RETURN NEW; END IF;
    IF TG_OP = 'UPDATE' AND OLD.status = 0 THEN RETURN NEW; END IF;
    INSERT INTO user_notifications ( recipient_user_id, actor_user_id, notification_type, notification_status, payload
    ) VALUES ( NEW.user_b_id, NEW.user_a_id, c_type_friend_match, 0, jsonb_build_object('friendship_id', NEW.id) );
    INSERT INTO user_notifications (recipient_user_id, actor_user_id, notification_type, notification_status, payload
    ) VALUES ( NEW.user_a_id, NEW.user_b_id, c_type_friend_match, 0, jsonb_build_object('friendship_id', NEW.id) );
    RETURN NEW; END; $$ LANGUAGE plpgsql;

-- Swipe et → karşılıklı like ise friendship oluştur
CREATE OR REPLACE FUNCTION fn_swipe_user(p_user_id INTEGER,p_target_user_id INTEGER,p_action SMALLINT)
    RETURNS TABLE (o_matched BOOLEAN, o_friendship_id BIGINT) AS $$ DECLARE v_a INTEGER; v_b INTEGER;
    v_friendship_id BIGINT; BEGIN IF p_user_id = p_target_user_id THEN RAISE EXCEPTION 'Kendinize swipe yapamazsınız.';
    END IF; IF p_action NOT IN (0, 1) THEN RAISE EXCEPTION 'Geçersiz action: %', p_action; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_user_id AND is_active) THEN
        RAISE EXCEPTION 'Kullanıcı aktif değil: %', p_user_id; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_target_user_id AND is_active) THEN
        RAISE EXCEPTION 'Hedef kullanıcı aktif değil: %', p_target_user_id; END IF;
    INSERT INTO friendship_swipes (user_id, target_user_id, action)
    VALUES (p_user_id, p_target_user_id, p_action) ON CONFLICT (user_id, target_user_id)
    DO UPDATE SET action = EXCLUDED.action, created_at = CURRENT_TIMESTAMP; o_matched := FALSE; o_friendship_id := NULL;
    IF p_action = 0 THEN IF EXISTS ( SELECT 1 FROM friendship_swipes WHERE user_id = p_target_user_id
        AND target_user_id = p_user_id AND action = 0 ) THEN v_a := LEAST(p_user_id, p_target_user_id);
            v_b := GREATEST(p_user_id, p_target_user_id); SELECT id INTO v_friendship_id FROM friendships
            WHERE user_a_id = v_a AND user_b_id = v_b AND status = 0 LIMIT 1; IF FOUND THEN o_matched := TRUE;
            o_friendship_id := v_friendship_id; END IF; END IF; END IF; RETURN NEXT; END; $$ LANGUAGE plpgsql;

-- Arkadaşlığı bitir
CREATE OR REPLACE FUNCTION fn_unfriend_user( p_user_id INTEGER, p_friend_user_id INTEGER) RETURNS TABLE (o_ended BOOLEAN)
    AS $$ DECLARE v_a INTEGER; v_b INTEGER; v_id BIGINT; BEGIN v_a := LEAST(p_user_id, p_friend_user_id);
    v_b := GREATEST(p_user_id, p_friend_user_id); SELECT id INTO v_id FROM friendships
    WHERE user_a_id = v_a AND user_b_id = v_b AND status = 0 FOR UPDATE; IF NOT FOUND THEN o_ended := FALSE; RETURN NEXT; RETURN;
    END IF; UPDATE friendships SET status = 2, ended_at = CURRENT_TIMESTAMP, ended_by_user_id = p_user_id WHERE id = v_id;
    o_ended := TRUE; RETURN NEXT; END; $$ LANGUAGE plpgsql;

COMMIT;