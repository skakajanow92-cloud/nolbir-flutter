-- ============================================================================
-- 209_formation_reject_procedures.sql
-- Kuruluş ve şube açma başvurularının reddedilmesi.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

CREATE OR REPLACE PROCEDURE sp_reject_institution_formation( p_application_id UUID, p_reviewer_user_id INTEGER,
    p_reviewer_institution_id INTEGER, p_reason TEXT) LANGUAGE plpgsql AS $$ DECLARE c_app_pending  CONSTANT SMALLINT := 0;
    c_app_rejected CONSTANT SMALLINT := 2;
    c_perm_approve_formation CONSTANT SMALLINT := 3008; v_app institution_formation_applications%ROWTYPE; BEGIN
    IF COALESCE(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'Red gerekçesi (rejection_reason) zorunludur.'; END IF;
    SELECT * INTO v_app FROM institution_formation_applications WHERE id = p_application_id FOR UPDATE;
    IF NOT FOUND OR v_app.institution_formation_application_status <> c_app_pending THEN
        RAISE EXCEPTION 'Karara bağlanacak bekleme durumunda bir başvuru bulunamadı: %', p_application_id; END IF;
    PERFORM fn_assert_reviewer_authorized(p_reviewer_user_id, p_reviewer_institution_id, c_perm_approve_formation, v_app.applicant_user_id);
    UPDATE institution_formation_applications SET institution_formation_application_status = c_app_rejected,
        reviewed_by_user_id = p_reviewer_user_id, reviewed_at = CURRENT_TIMESTAMP, rejection_reason = p_reason
    WHERE id = p_application_id; END; $$;

CREATE OR REPLACE PROCEDURE sp_reject_branch_application( p_application_id UUID, p_reviewer_user_id INTEGER,
    p_reviewer_institution_id INTEGER, p_reason TEXT) LANGUAGE plpgsql AS $$ DECLARE
    c_app_pending  CONSTANT SMALLINT := 0; c_app_rejected CONSTANT SMALLINT := 2;
    c_perm_approve_branch CONSTANT SMALLINT := 3009; v_app institution_branch_applications%ROWTYPE; BEGIN
    IF COALESCE(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'Red gerekçesi (rejection_reason) zorunludur.'; END IF;
    SELECT * INTO v_app FROM institution_branch_applications WHERE id = p_application_id FOR UPDATE;
    IF NOT FOUND OR v_app.institution_branch_application_status <> c_app_pending THEN
        RAISE EXCEPTION 'Karara bağlanacak bekleme durumunda bir başvuru bulunamadı: %', p_application_id; END IF;
    PERFORM fn_assert_reviewer_authorized(p_reviewer_user_id, p_reviewer_institution_id, c_perm_approve_branch,
        v_app.applicant_user_id, v_app.institution_id); UPDATE institution_branch_applications
    SET institution_branch_application_status = c_app_rejected, reviewed_by_user_id = p_reviewer_user_id,
        reviewed_at = CURRENT_TIMESTAMP, rejection_reason = p_reason WHERE id = p_application_id; END; $$;

COMMIT;