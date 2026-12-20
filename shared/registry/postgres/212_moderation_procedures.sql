-- ============================================================================
-- 212_moderation_procedures.sql
-- Moderasyon: içerik şikayeti, şikayet inceleme, kullanıcı ban/unban.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- İçerik şikayeti (kullanıcı)
CREATE OR REPLACE PROCEDURE sp_report_content( p_reporter_user_id INTEGER, p_target_type SMALLINT,
    p_target_id TEXT, p_reason_code SMALLINT, p_reason_description TEXT DEFAULT NULL, p_evidence_media_ids UUID[] DEFAULT '{}'
    ) LANGUAGE plpgsql AS $$ BEGIN IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_reporter_user_id AND is_active) THEN
        RAISE EXCEPTION 'Şikayetçi kullanıcı bulunamadı veya aktif değil: %', p_reporter_user_id; END IF;
    IF p_target_type = 0 THEN IF EXISTS (SELECT 1 FROM social_posts WHERE id = p_target_id::uuid AND author_user_id = p_reporter_user_id) THEN
            RAISE EXCEPTION 'Kendi postunuzu şikayet edemezsiniz.'; END IF; ELSIF p_target_type = 1 THEN
        IF EXISTS (SELECT 1 FROM social_post_comments WHERE id = p_target_id::bigint AND user_id = p_reporter_user_id) THEN
            RAISE EXCEPTION 'Kendi yorumunuzu şikayet edemezsiniz.'; END IF; ELSIF p_target_type = 2 THEN
        IF p_target_id::integer = p_reporter_user_id THEN RAISE EXCEPTION 'Kendinizi şikayet edemezsiniz.';  END IF; END IF;
    INSERT INTO content_reports ( reporter_user_id, target_type, target_id, reason_code,
        reason_description, evidence_media_ids, report_status ) VALUES (
        p_reporter_user_id, p_target_type, p_target_id, p_reason_code,
        p_reason_description, p_evidence_media_ids, 0 ); END; $$;

-- Şikayeti incele (moderatör)
CREATE OR REPLACE PROCEDURE sp_moderate_report( p_report_id BIGINT, p_moderator_user_id INTEGER,
    p_decision SMALLINT, p_action_type SMALLINT DEFAULT NULL, p_reason TEXT DEFAULT NULL) LANGUAGE plpgsql AS $$ DECLARE
    v_report content_reports%ROWTYPE; v_action_id BIGINT; BEGIN
    IF NOT fn_is_moderator(p_moderator_user_id) THEN RAISE EXCEPTION 'Moderatör değilsiniz: user_id=%', p_moderator_user_id;
    END IF; IF p_decision NOT IN (1, 2) THEN RAISE EXCEPTION 'Geçersiz karar: % (1=VALID, 2=INVALID)', p_decision; END IF;
    SELECT * INTO v_report FROM content_reports WHERE id = p_report_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Şikayet bulunamadı: %', p_report_id; END IF;
    IF v_report.report_status <> 0 THEN RAISE EXCEPTION 'Şikayet zaten sonuçlanmış (status: %)', v_report.report_status;
    END IF; IF p_decision = 1 THEN
        IF p_action_type IS NULL THEN RAISE EXCEPTION 'VALID kararda action_type zorunlu'; END IF;
        v_action_id := fn_apply_moderation_action(p_report_id, p_moderator_user_id, p_action_type, p_reason);
        IF v_report.target_type = 0 AND p_action_type IN (0, 1) THEN
            UPDATE social_posts SET post_status = CASE p_action_type WHEN 0 THEN 2 ELSE 4 END, updated_at = CURRENT_TIMESTAMP
            WHERE id = v_report.target_id::uuid; ELSIF v_report.target_type = 1 AND p_action_type IN (3, 4) THEN
            UPDATE social_post_comments SET comment_status = 2, updated_at = CURRENT_TIMESTAMP
            WHERE id = v_report.target_id::bigint; END IF; ELSE
        UPDATE content_reports SET report_status = 2, reviewed_by_user_id = p_moderator_user_id, reviewed_at = CURRENT_TIMESTAMP
        WHERE id = p_report_id; END IF; END; $$;

-- Kullanıcı banla
CREATE OR REPLACE PROCEDURE sp_ban_user( p_user_id INTEGER, p_moderator_user_id INTEGER, p_ban_type SMALLINT,
    p_reason TEXT, p_expires_at TIMESTAMP WITH TIME ZONE DEFAULT NULL,
    p_metadata JSONB DEFAULT '{}'::jsonb ) LANGUAGE plpgsql AS $$ DECLARE v_ban_id BIGINT; v_platform_id INTEGER; BEGIN
    IF NOT fn_is_moderator(p_moderator_user_id) THEN RAISE EXCEPTION 'Moderatör değilsiniz: user_id=%', p_moderator_user_id; END IF;
    IF p_ban_type NOT IN (0, 1) THEN RAISE EXCEPTION 'Geçersiz ban türü: %', p_ban_type; END IF;
    IF COALESCE(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'Ban sebebi zorunlu.'; END IF;
    IF p_ban_type = 0 AND p_expires_at IS NULL THEN RAISE EXCEPTION 'TEMPORARY ban için expires_at zorunlu.';
    END IF; IF p_ban_type = 1 AND p_expires_at IS NOT NULL THEN RAISE EXCEPTION 'PERMANENT ban için expires_at NULL olmalı.';
    END IF; IF p_ban_type = 0 AND p_expires_at <= CURRENT_TIMESTAMP THEN RAISE EXCEPTION 'expires_at gelecekte olmalı.'; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_user_id) THEN RAISE EXCEPTION 'Kullanıcı bulunamadı: %', p_user_id;
    END IF; IF p_user_id = p_moderator_user_id THEN RAISE EXCEPTION 'Kendinizi banlayamazsınız.'; END IF;
    IF EXISTS (SELECT 1 FROM user_bans WHERE user_id = p_user_id AND ban_status = 0) THEN
        RAISE EXCEPTION 'Kullanıcının zaten aktif banı var: user_id=%', p_user_id; END IF;
    INSERT INTO user_bans ( user_id, moderator_user_id, ban_type, ban_status, reason, metadata, expires_at
    ) VALUES ( p_user_id, p_moderator_user_id, p_ban_type, 0, p_reason, p_metadata, p_expires_at ) RETURNING id INTO v_ban_id;
    INSERT INTO moderation_actions ( moderator_user_id, action_type, target_type, target_id, reason, metadata ) VALUES (
        p_moderator_user_id, CASE p_ban_type WHEN 0 THEN 7 ELSE 8 END,
        2, p_user_id::text, p_reason, jsonb_build_object('ban_id', v_ban_id, 'ban_type', p_ban_type, 'expires_at',
        p_expires_at) );
    UPDATE users SET is_active = false WHERE id = p_user_id;
    PERFORM fn_revoke_user_sessions(p_user_id, 4::smallint, p_moderator_user_id, NULL); END; $$;

-- Banı kaldır
CREATE OR REPLACE PROCEDURE sp_unban_user( p_ban_id BIGINT, p_moderator_user_id INTEGER, p_revocation_reason TEXT DEFAULT NULL
    ) LANGUAGE plpgsql AS $$ DECLARE v_ban user_bans%ROWTYPE; BEGIN IF NOT fn_is_moderator(p_moderator_user_id) THEN
        RAISE EXCEPTION 'Moderatör değilsiniz: user_id=%', p_moderator_user_id; END IF;
    SELECT * INTO v_ban FROM user_bans WHERE id = p_ban_id FOR UPDATE; IF NOT FOUND THEN RAISE EXCEPTION 'Ban bulunamadı: %',
    p_ban_id; END IF; IF v_ban.ban_status <> 0 THEN RAISE EXCEPTION 'Ban aktif değil (status: %)', v_ban.ban_status; END IF;
    UPDATE user_bans SET ban_status = 2, revoked_at = CURRENT_TIMESTAMP, revoked_by_user_id = p_moderator_user_id,
        revocation_reason = p_revocation_reason WHERE id = p_ban_id; INSERT INTO moderation_actions (
        moderator_user_id, action_type, target_type, target_id, reason, metadata ) VALUES ( p_moderator_user_id, 9,
        2, v_ban.user_id::text, p_revocation_reason, jsonb_build_object('ban_id', p_ban_id) );
    IF NOT EXISTS (SELECT 1 FROM user_bans WHERE user_id = v_ban.user_id AND ban_status = 0) THEN
        UPDATE users SET is_active = true WHERE id = v_ban.user_id; END IF; END; $$;

COMMIT;