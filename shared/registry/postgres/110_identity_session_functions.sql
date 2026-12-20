-- ============================================================================
-- 110_identity_session_functions.sql
-- Oturum açma kaydı, geçerlilik, heartbeat, iptal, süresi dolmuş temizliği,
-- çalışan aktivite özeti.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- 1) OTURUM AÇMA KAYDI
CREATE OR REPLACE FUNCTION fn_record_auth_session( p_user_id INTEGER, p_token_jti UUID, p_device_info TEXT,
    p_ip_address VARCHAR(64), p_expires_at TIMESTAMP WITH TIME ZONE) RETURNS UUID AS $$ DECLARE
    c_max_session_days CONSTANT INTEGER := 30;
    c_tolerance CONSTANT INTERVAL := INTERVAL '1 second'; v_id UUID; BEGIN
    IF p_token_jti IS NULL THEN RAISE EXCEPTION 'token_jti zorunludur!'; END IF;
    IF p_expires_at IS NULL OR p_expires_at <= CURRENT_TIMESTAMP - c_tolerance THEN
        RAISE EXCEPTION 'Oturum bitiş zamanı geçersiz (geçmişte): %', p_expires_at; END IF;
    IF p_expires_at > CURRENT_TIMESTAMP + make_interval(days => c_max_session_days) + c_tolerance THEN
        RAISE EXCEPTION 'Oturum bitiş zamanı en fazla % gün olmalı: %',
            c_max_session_days, p_expires_at; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_user_id AND is_active) THEN
        RAISE EXCEPTION 'Kullanıcı bulunamadı veya aktif değil: %', p_user_id; END IF;
    IF EXISTS (SELECT 1 FROM auth_sessions WHERE token_jti = p_token_jti) THEN
        RAISE EXCEPTION 'Bu token_jti ile zaten bir oturum kayıtlı!'; END IF;
    INSERT INTO auth_sessions (user_id, token_jti, device_info, ip_address, expires_at)
    VALUES (p_user_id, p_token_jti, p_device_info, p_ip_address, p_expires_at) RETURNING id INTO v_id;
    RETURN v_id; END; $$ LANGUAGE plpgsql;

-- 2) OTURUM GEÇERLİLİĞİ ve HEARTBEAT
CREATE OR REPLACE FUNCTION fn_is_session_valid(p_token_jti UUID) RETURNS BOOLEAN AS $$
    SELECT EXISTS ( SELECT 1 FROM auth_sessions s JOIN users u ON u.id = s.user_id AND u.is_active
        WHERE s.token_jti = p_token_jti AND s.is_active AND s.expires_at > CURRENT_TIMESTAMP ); $$ LANGUAGE sql STABLE;

CREATE OR REPLACE FUNCTION fn_touch_auth_session(p_token_jti UUID, p_min_interval_seconds INTEGER DEFAULT 60)
    RETURNS BOOLEAN AS $$ DECLARE v_id UUID; v_last TIMESTAMP WITH TIME ZONE; BEGIN SELECT s.id, s.last_seen_at INTO
    v_id, v_last FROM auth_sessions s JOIN users u ON u.id = s.user_id AND u.is_active
    WHERE s.token_jti = p_token_jti AND s.is_active AND s.expires_at > CURRENT_TIMESTAMP;
    IF NOT FOUND THEN RETURN FALSE; END IF; IF v_last IS NULL OR v_last < CURRENT_TIMESTAMP - make_interval
    (secs => p_min_interval_seconds) THEN UPDATE auth_sessions SET last_seen_at = CURRENT_TIMESTAMP WHERE id = v_id;
    END IF; RETURN TRUE; END; $$ LANGUAGE plpgsql;

-- 3) İPTAL (REVOCATION)
CREATE OR REPLACE FUNCTION fn_revoke_session( p_token_jti UUID, p_reason SMALLINT DEFAULT 0,
    p_revoked_by_user_id INTEGER DEFAULT NULL
    ) RETURNS BOOLEAN AS $$ DECLARE v_rows INTEGER; BEGIN IF p_revoked_by_user_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM users WHERE id = p_revoked_by_user_id AND is_active) THEN
        RAISE EXCEPTION 'İptal eden kullanıcı bulunamadı veya aktif değil: %', p_revoked_by_user_id; END IF;
    UPDATE auth_sessions SET is_active = false, revoked_at = CURRENT_TIMESTAMP, revoked_reason = p_reason,
        revoked_by_user_id = p_revoked_by_user_id WHERE token_jti = p_token_jti AND is_active;
    GET DIAGNOSTICS v_rows = ROW_COUNT; IF v_rows > 0 THEN PERFORM pg_notify('auth_session_revoked', p_token_jti::text);
    END IF; RETURN v_rows > 0; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_revoke_user_sessions( p_user_id INTEGER, p_reason SMALLINT, p_revoked_by_user_id
    INTEGER DEFAULT NULL, p_except_jti UUID DEFAULT NULL) RETURNS INTEGER AS $$ DECLARE v_count INTEGER; BEGIN
    UPDATE auth_sessions SET is_active = false, revoked_at = CURRENT_TIMESTAMP, revoked_reason = p_reason,
        revoked_by_user_id = p_revoked_by_user_id WHERE user_id = p_user_id AND is_active AND (p_except_jti IS NULL
        OR token_jti <> p_except_jti); GET DIAGNOSTICS v_count = ROW_COUNT; IF v_count > 0 THEN
        PERFORM pg_notify('auth_session_revoked', 'user:' || p_user_id); END IF;
    RETURN v_count; END; $$ LANGUAGE plpgsql;

-- Kullanıcı pasife alınınca bütün oturumları kendiliğinden kapat
CREATE OR REPLACE FUNCTION fn_trg_revoke_sessions_on_user_deactivation() RETURNS TRIGGER AS $$ DECLARE
    c_reason_user_deactivated CONSTANT SMALLINT := 4; BEGIN
    PERFORM fn_revoke_user_sessions(NEW.id, c_reason_user_deactivated, NULL, NULL); RETURN NULL; END; $$ LANGUAGE plpgsql;

-- Süresi dolmuş ama açık görünen oturumları kapatır
CREATE OR REPLACE FUNCTION fn_expire_auth_sessions(p_expired_reason SMALLINT) RETURNS INTEGER AS $$ DECLARE v_count INTEGER; BEGIN
    UPDATE auth_sessions SET is_active = false, revoked_at = expires_at, revoked_reason = p_expired_reason
    WHERE is_active AND expires_at <= CURRENT_TIMESTAMP; GET DIAGNOSTICS v_count = ROW_COUNT; RETURN v_count; END; $$ LANGUAGE plpgsql;

-- 4) RAPORLAMA: kurumun çalışanlarının aktiflik özeti
CREATE OR REPLACE FUNCTION fn_worker_activity_summary( p_institution_id INTEGER, p_requested_by_user_id INTEGER,
    p_from TIMESTAMP WITH TIME ZONE, p_to TIMESTAMP WITH TIME ZONE ) RETURNS TABLE ( o_user_id INTEGER, o_worker_name VARCHAR,
    o_session_count BIGINT, o_active_duration INTERVAL, o_last_seen_at TIMESTAMP WITH TIME ZONE) AS $$ BEGIN
    IF p_from IS NULL OR p_to IS NULL OR p_to <= p_from THEN RAISE EXCEPTION 'Geçersiz tarih aralığı!'; END IF;
    IF NOT EXISTS (SELECT 1 FROM institution_shareholders WHERE institution_id = p_institution_id
    AND user_id = p_requested_by_user_id AND is_active AND board_member) THEN RAISE EXCEPTION
        'Aktivite raporunu yalnızca kurumun yönetim kurulu üyeleri görebilir! user_id: %, institution_id: %',
            p_requested_by_user_id, p_institution_id; END IF; RETURN QUERY WITH staff AS ( SELECT DISTINCT p.user_id
            FROM worker_institution_positions p WHERE p.institution_id = p_institution_id AND p.is_active ),
    s AS (
        SELECT a.user_id, GREATEST(a.issued_at, p_from) AS a_start, LEAST(a.last_seen_at, p_to)   AS a_end
        FROM auth_sessions a JOIN staff ON staff.user_id = a.user_id WHERE a.issued_at <= p_to
        AND a.last_seen_at >= p_from AND a.last_seen_at > a.issued_at ), m AS (
        SELECT s.*, MAX(a_end) OVER (PARTITION BY user_id ORDER BY a_start, a_end
        ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS prev_end FROM s ),
    g AS (
        SELECT m.*, SUM(CASE WHEN prev_end IS NULL OR a_start > prev_end THEN 1 ELSE 0 END)
                    OVER (PARTITION BY user_id ORDER BY a_start, a_end) AS grp FROM m ), isl AS (
        SELECT user_id, MIN(a_start) AS i_start, MAX(a_end) AS i_end FROM g GROUP BY user_id, grp ), dur AS (
        SELECT user_id, SUM(i_end - i_start) AS total FROM isl GROUP BY user_id ), cnt AS (
        SELECT a.user_id, COUNT(*) AS n, MAX(a.last_seen_at) AS last_seen FROM auth_sessions a JOIN staff
        ON staff.user_id = a.user_id WHERE a.issued_at BETWEEN p_from AND p_to GROUP BY a.user_id )
    SELECT staff.user_id, w.worker_name, COALESCE(cnt.n, 0), dur.total, cnt.last_seen FROM staff
    LEFT JOIN workers w ON w.user_id = staff.user_id LEFT JOIN cnt ON cnt.user_id = staff.user_id
    LEFT JOIN dur ON dur.user_id = staff.user_id ORDER BY dur.total DESC NULLS LAST; END; $$ LANGUAGE plpgsql STABLE;

COMMIT;