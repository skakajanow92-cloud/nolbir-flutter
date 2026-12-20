-- ============================================================================
-- 135_gdpr_functions.sql
-- GDPR kullanıcı anonimleştirme (defter bütünlüğünü bozmadan).
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Kullanıcı kişisel verilerini, defter (FK) bütünlüğünü bozmadan siler / anonimleştirir
CREATE OR REPLACE FUNCTION fn_anonymize_user_pii(p_user_id INT, p_processed_by_user_id INT)
RETURNS BOOLEAN AS $$ DECLARE
    c_req_completed     CONSTANT SMALLINT := 4;
    c_revoke_anonymized CONSTANT SMALLINT := 6;
    v_user users%ROWTYPE; v_hash TEXT; v_name TEXT; BEGIN
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_processed_by_user_id AND is_active) THEN
        RAISE EXCEPTION 'Geçersiz veya pasif yetkili kullanıcı: %', p_processed_by_user_id; END IF;
    SELECT * INTO v_user FROM users WHERE id = p_user_id FOR UPDATE; IF NOT FOUND THEN
        RAISE EXCEPTION 'Kullanıcı bulunamadı: %', p_user_id; END IF;
    IF v_user.email LIKE '%@deleted.local' THEN RAISE EXCEPTION 'Kullanıcı zaten anonimleştirilmiş: %', p_user_id; END IF;
    IF NOT EXISTS ( SELECT 1 FROM gdpr_anonymization_requests r
        WHERE r.user_id = p_user_id AND r.request_status IN (0, 1, 2) AND (r.approval_id IS NULL
        OR EXISTS (SELECT 1 FROM approvals a WHERE a.id = r.approval_id AND a.approval_status = 1)) ) THEN
        RAISE EXCEPTION 'Kullanıcı için açık ve onaylanmış anonimleştirme talebi yok: %', p_user_id; END IF;
    IF EXISTS (SELECT 1 FROM wallets WHERE user_id = p_user_id AND wallet_status <> 2 AND balance > 0) THEN
        RAISE EXCEPTION 'Kullanıcının bakiyeli aktif cüzdanı var, önce kapatılmalı: %', p_user_id; END IF;
    IF EXISTS (SELECT 1 FROM institution_shareholders WHERE user_id = p_user_id AND is_active)
       OR EXISTS (SELECT 1 FROM worker_institution_positions WHERE user_id = p_user_id AND is_active) THEN
        RAISE EXCEPTION 'Kullanıcının aktif ortaklığı veya pozisyonu var, önce ayrılma süreci tamamlanmalı: %', p_user_id; END IF;
    IF EXISTS (SELECT 1 FROM withdrawal_requests WHERE user_id = p_user_id AND withdrawal_status IN (0, 1, 2, 3, 4)) THEN
        RAISE EXCEPTION 'Kullanıcının açık para çekme talebi var: %', p_user_id; END IF;
    v_hash := encode(sha256(convert_to(p_user_id::text || clock_timestamp()::text || gen_random_uuid()::text, 'UTF8')), 'hex');
    v_name := SUBSTRING(v_hash FROM 1 FOR 8);
    UPDATE users SET full_name = 'ANONYMIZED_USER_' || v_name,
        user_name = 'anon_' || SUBSTRING(v_hash FROM 1 FOR 12),
        email = 'anonymized_' || SUBSTRING(v_hash FROM 1 FOR 12) || '@deleted.local',
        phone_no = NULL, birth_date = NULL, gender = NULL, password_hash = NULL, digital_pin = NULL, provisioning_error = NULL,
        is_active = FALSE WHERE id = p_user_id;
    UPDATE workers SET worker_name = 'ANON_' || v_name WHERE user_id = p_user_id;
    UPDATE user_country_documents SET document_number = NULL, rejection_reason = NULL WHERE user_id = p_user_id;
    UPDATE auth_sessions SET is_active = FALSE, revoked_at = CURRENT_TIMESTAMP,
        revoked_reason = c_revoke_anonymized, revoked_by_user_id = p_processed_by_user_id WHERE user_id = p_user_id AND is_active;
    UPDATE gdpr_anonymization_requests r SET request_status = c_req_completed,
        processed_by_user_id = p_processed_by_user_id,
        anonymized_fields = '["full_name","user_name","email","phone_no","birth_date","gender","password_hash","digital_pin","provisioning_error","worker_name","document_number"]'::jsonb,
        processed_at = CURRENT_TIMESTAMP WHERE r.user_id = p_user_id AND r.request_status IN (0, 1, 2)
      AND (r.approval_id IS NULL OR EXISTS (SELECT 1 FROM approvals a WHERE a.id = r.approval_id AND a.approval_status = 1));
    RETURN TRUE; END; $$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, nolbir_flutter;
REVOKE ALL ON FUNCTION fn_anonymize_user_pii(INT, INT) FROM PUBLIC;

COMMIT;