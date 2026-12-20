-- ============================================================================
-- 108_moderation_conflict_functions.sql
-- Değerlendirme moderasyonu, ban yönetimi, moderatör kontrolü.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- 3) DEĞERLENDİRME MODERASYONUNDA ÇIKAR ÇATIŞMASI BARİYERİ
CREATE OR REPLACE FUNCTION fn_check_rating_moderation_conflict() RETURNS TRIGGER AS $$ DECLARE
    c_rating_hidden CONSTANT SMALLINT := 2; BEGIN
    IF NEW.rating_status IS NOT DISTINCT FROM OLD.rating_status THEN RETURN NEW; END IF;
    IF NEW.rating_status = c_rating_hidden OR OLD.rating_status = c_rating_hidden THEN
        IF NEW.moderated_by_user_id IS NULL THEN RAISE EXCEPTION
            'Değerlendirmeyi gizlemek veya geri açmak için moderatör (moderated_by_user_id) zorunludur! rating_id: %', NEW.id; END IF;
        IF NEW.rating_status = c_rating_hidden AND COALESCE(btrim(NEW.moderation_reason), '') = '' THEN
            RAISE EXCEPTION 'Değerlendirmeyi gizlemek için gerekçe (moderation_reason) zorunludur! rating_id: %', NEW.id; END IF; END IF;
    IF NEW.moderated_by_user_id IS NOT NULL THEN IF NOT EXISTS (SELECT 1 FROM users WHERE id = NEW.moderated_by_user_id AND is_active) THEN
            RAISE EXCEPTION 'Moderatör kullanıcı bulunamadı veya aktif değil: %', NEW.moderated_by_user_id; END IF;
        IF NEW.moderated_by_user_id IS NOT DISTINCT FROM NEW.target_user_id THEN
            RAISE EXCEPTION 'Çıkar çatışması: Kendisi hakkındaki değerlendirmeyi moderasyona alamazsınız! user_id: %',
            NEW.moderated_by_user_id; END IF; IF NEW.target_institution_id IS NOT NULL
           AND fn_is_user_affiliated_with_institution(NEW.moderated_by_user_id, NEW.target_institution_id) THEN
            RAISE EXCEPTION 'Çıkar çatışması: Moderatör, değerlendirmenin hedefi olan kuruma bağlı (ortak/çalışan)! user_id: %, institution_id: %',
            NEW.moderated_by_user_id, NEW.target_institution_id; END IF; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- Kullanıcı moderatör mü?
CREATE OR REPLACE FUNCTION fn_is_moderator(p_user_id INTEGER) RETURNS BOOLEAN AS $$ DECLARE v_platform_id INTEGER; BEGIN
    SELECT i.id INTO v_platform_id FROM institutions i JOIN institution_licenses l ON l.institution_id = i.id
    WHERE l.license_type = 0 AND l.license_status = 0 AND i.is_active LIMIT 1;
    IF v_platform_id IS NULL THEN RETURN FALSE; END IF;
    RETURN fn_user_has_permission(p_user_id, v_platform_id, 3401::smallint)
    OR fn_user_has_permission(p_user_id, v_platform_id, 3015::smallint); END; $$ LANGUAGE plpgsql STABLE;

-- Şikayet çözüldüğünde: report_status güncelle + moderasyon eylemi aç
CREATE OR REPLACE FUNCTION fn_apply_moderation_action( p_report_id BIGINT, p_moderator_user_id INTEGER, p_action_type SMALLINT,
    p_reason TEXT) RETURNS BIGINT AS $$ DECLARE v_report content_reports%ROWTYPE; v_action_id BIGINT; BEGIN
    SELECT * INTO v_report FROM content_reports WHERE id = p_report_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Şikayet bulunamadı: %', p_report_id; END IF; IF v_report.report_status <> 0 THEN
        RAISE EXCEPTION 'Şikayet zaten sonuçlanmış (status: %)', v_report.report_status; END IF;
    INSERT INTO moderation_actions ( moderator_user_id, action_type, target_type, target_id, report_id, reason
    ) VALUES ( p_moderator_user_id, p_action_type, v_report.target_type, v_report.target_id, p_report_id, p_reason
    ) RETURNING id INTO v_action_id; UPDATE content_reports SET report_status = 1,
        reviewed_by_user_id = p_moderator_user_id, reviewed_at = CURRENT_TIMESTAMP, moderation_action_id = v_action_id
    WHERE id = p_report_id; RETURN v_action_id; END; $$ LANGUAGE plpgsql;

-- Kullanıcının aktif banı var mı?
CREATE OR REPLACE FUNCTION fn_get_active_ban(p_user_id INTEGER) RETURNS TABLE ( ban_id BIGINT, ban_type SMALLINT, reason TEXT,
    banned_at TIMESTAMP WITH TIME ZONE, expires_at TIMESTAMP WITH TIME ZONE) AS $$ SELECT b.id, b.ban_type,
    b.reason, b.banned_at, b.expires_at FROM user_bans b WHERE b.user_id = p_user_id AND b.ban_status = 0
    AND (b.ban_type = 1 OR b.expires_at > CURRENT_TIMESTAMP) LIMIT 1; $$ LANGUAGE sql STABLE;

-- Otomatik süresi dolmuş banları temizle (cron çağırır)
CREATE OR REPLACE FUNCTION fn_expire_user_bans() RETURNS INTEGER AS $$ DECLARE v_count INTEGER; BEGIN
    WITH expired AS ( SELECT id, user_id FROM user_bans WHERE ban_status = 0 AND ban_type = 0 AND expires_at <= CURRENT_TIMESTAMP
        FOR UPDATE SKIP LOCKED ) UPDATE user_bans b SET ban_status = 1 FROM expired WHERE b.id = expired.id;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    UPDATE users u SET is_active = true WHERE u.id IN ( SELECT DISTINCT b.user_id FROM user_bans b WHERE b.ban_status = 1
        AND NOT EXISTS (SELECT 1 FROM user_bans b2 WHERE b2.user_id = b.user_id AND b2.ban_status = 0) ) AND u.is_active = false;
    RETURN v_count; END; $$ LANGUAGE plpgsql;

COMMIT;