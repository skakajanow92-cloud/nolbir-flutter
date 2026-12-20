-- ============================================================================
-- 121_approval_functions.sql
-- Onay motoru: oy öncesi hazırlık, oy sonrası ağırlıklı sayım,
-- onay dağıtıcısı (tüm approval_type dalları), reddedilen talep işleyicisi.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- OY ÖNCESİ: onay açık mı, süresi geçmedi mi, oy hakkı var mı
CREATE OR REPLACE FUNCTION fn_prepare_approval_vote() RETURNS TRIGGER AS $$ DECLARE
    c_appr_pending CONSTANT SMALLINT := 0;
    v_status  SMALLINT; v_expires TIMESTAMP WITH TIME ZONE; v_vtype SMALLINT; v_weight NUMERIC(10,4); BEGIN
    SELECT approval_status, expires_at INTO v_status, v_expires
    FROM approvals WHERE id = NEW.approval_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'İlişkili approvals kaydı bulunamadı! approval_id: %', NEW.approval_id;
    END IF; IF v_status <> c_appr_pending THEN
        RAISE EXCEPTION 'Bu başvuru zaten sonuçlandırılmış (approval_status: %)!', v_status; END IF;
    IF v_expires IS NOT NULL AND v_expires < CURRENT_TIMESTAMP THEN
        RAISE EXCEPTION 'Başvurunun oylama süresi dolmuş! (bitiş: %)', v_expires; END IF;
    SELECT voter_type, vote_weight INTO v_vtype, v_weight FROM approval_eligible_voters WHERE
     approval_id = NEW.approval_id AND voter_id = NEW.voter_id; IF NOT FOUND THEN
        RAISE EXCEPTION 'Bu başvuru için oy hakkınız yok! approval_id: %, voter_id: %', NEW.approval_id, NEW.voter_id; END IF;
    NEW.voter_type  := v_vtype; NEW.vote_weight := v_weight; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- OY SONRASI: ağırlıklı sayım ve sonuçlandırma
CREATE OR REPLACE FUNCTION fn_process_approval_vote() RETURNS TRIGGER AS $$ DECLARE
    c_appr_approved CONSTANT SMALLINT := 1; c_appr_rejected CONSTANT SMALLINT := 2; v_a approvals%ROWTYPE; BEGIN
    IF NEW.vote THEN UPDATE approvals SET approve_weight = approve_weight + NEW.vote_weight, updated_at = CURRENT_TIMESTAMP
        WHERE id = NEW.approval_id RETURNING * INTO v_a; ELSE
        UPDATE approvals SET reject_weight = reject_weight + NEW.vote_weight, updated_at = CURRENT_TIMESTAMP
        WHERE id = NEW.approval_id RETURNING * INTO v_a; END IF; IF v_a.total_weight <= 0 THEN
        RAISE EXCEPTION 'Onay kaydında toplam oy ağırlığı tanımsız! approval_id: %', NEW.approval_id;  END IF;
    IF v_a.approve_weight >= v_a.approval_threshold * v_a.total_weight THEN
        UPDATE approvals SET approval_status = c_appr_approved, decided_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
        WHERE id = NEW.approval_id; PERFORM fn_provision_approved_request(NEW.approval_id);
    ELSIF v_a.reject_weight > (1 - v_a.approval_threshold) * v_a.total_weight THEN
        UPDATE approvals SET approval_status = c_appr_rejected, decided_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
        WHERE id = NEW.approval_id; PERFORM fn_handle_rejected_request(NEW.approval_id); END IF; RETURN NULL; END; $$ LANGUAGE plpgsql;

-- ONAY DAĞITICISI
CREATE OR REPLACE FUNCTION fn_provision_approved_request( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    c_apt_institution_formation CONSTANT SMALLINT := 0; c_apt_branch_opening CONSTANT SMALLINT := 1;
    c_apt_branch_closure CONSTANT SMALLINT := 2; c_apt_institution_closure CONSTANT SMALLINT := 3;
    c_apt_partner_admission CONSTANT SMALLINT := 4; c_apt_partner_exit CONSTANT SMALLINT := 5;
    c_apt_profit_distribution CONSTANT SMALLINT := 6; c_apt_exit_settlement CONSTANT SMALLINT := 7;
    c_apt_license_grant CONSTANT SMALLINT := 8; c_apt_dispute_award CONSTANT SMALLINT := 9;
    c_apt_gdpr_anonymization CONSTANT SMALLINT := 10; c_apt_formation_platform CONSTANT SMALLINT := 14;
    c_apt_branch_opening_platform CONSTANT SMALLINT := 15; c_closure_approved CONSTANT SMALLINT := 1;
    c_apt_partner_exit_platform CONSTANT SMALLINT := 16;  c_apt_institution_closure_platform CONSTANT SMALLINT := 17; v_type SMALLINT;
    BEGIN SELECT approval_type INTO v_type FROM approvals WHERE id = p_approval_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onay kaydı bulunamadı: %', p_approval_id; END IF;
    IF v_type = c_apt_institution_formation THEN PERFORM fn_provision_institution_formation_internal(p_approval_id);
    ELSIF v_type = c_apt_branch_opening THEN PERFORM fn_provision_branch_opening_internal(p_approval_id);
    ELSIF v_type = c_apt_formation_platform THEN PERFORM fn_provision_institution_formation_external(p_approval_id);
    ELSIF v_type = c_apt_branch_opening_platform THEN PERFORM fn_provision_branch_opening_external(p_approval_id);
    ELSIF v_type = c_apt_partner_admission THEN PERFORM fn_provision_partner_admission(p_approval_id);
    ELSIF v_type = c_apt_partner_exit THEN PERFORM fn_provision_partner_exit_internal(p_approval_id);
    ELSIF v_type = c_apt_partner_exit_platform THEN PERFORM fn_provision_partner_exit_external(p_approval_id);
    ELSIF v_type = 20 THEN PERFORM fn_provision_worker_termination_internal(p_approval_id);
    ELSIF v_type = 21 THEN PERFORM fn_provision_worker_termination_external(p_approval_id);
    ELSIF v_type = c_apt_profit_distribution THEN NULL;
    ELSIF v_type = c_apt_exit_settlement THEN NULL;
    ELSIF v_type = c_apt_license_grant THEN NULL;
    ELSIF v_type = c_apt_dispute_award THEN NULL;
    ELSIF v_type = c_apt_gdpr_anonymization THEN
        DECLARE v_user_id INTEGER; BEGIN SELECT (request_data->>'user_id')::int INTO v_user_id
            FROM approvals WHERE id = p_approval_id; IF v_user_id IS NOT NULL THEN
                PERFORM fn_anonymize_user_pii(v_user_id, NULL); END IF; END;
    ELSIF v_type = c_apt_branch_closure THEN PERFORM fn_provision_branch_closure_internal(p_approval_id);
    ELSIF v_type = 23 THEN PERFORM fn_provision_branch_closure_external(p_approval_id);
    ELSIF v_type = 24 THEN PERFORM fn_provision_branch_suspension(p_approval_id);
    ELSIF v_type = 25 THEN PERFORM fn_provision_branch_reactivation(p_approval_id);
    ELSIF v_type = c_apt_institution_closure THEN PERFORM fn_provision_institution_closure_internal(p_approval_id);
    ELSIF v_type =  c_apt_institution_closure_platform THEN PERFORM fn_provision_institution_closure_external(p_approval_id);
    ELSIF v_type = 18 THEN PERFORM fn_provision_institution_suspension(p_approval_id);
    ELSIF v_type = 19 THEN PERFORM fn_provision_institution_reactivation(p_approval_id);
        END IF; END; $$ LANGUAGE plpgsql;

-- Reddedilen talebin yan kayıtlarını kapatır
CREATE OR REPLACE FUNCTION fn_handle_rejected_request( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    c_apt_institution_formation CONSTANT SMALLINT := 0; c_apt_branch_opening CONSTANT SMALLINT := 1;
    c_apt_branch_closure CONSTANT SMALLINT := 2; c_apt_institution_closure CONSTANT SMALLINT := 3;
    c_apt_partner_admission CONSTANT SMALLINT := 4; c_apt_partner_exit CONSTANT SMALLINT := 5;
    c_apt_formation_platform CONSTANT SMALLINT := 14; c_apt_branch_opening_platform CONSTANT SMALLINT := 15;
    c_contrib_pending CONSTANT SMALLINT := 0; c_contrib_cancelled CONSTANT SMALLINT := 2;
    c_apt_partner_exit_platform CONSTANT SMALLINT := 16; c_apt_institution_closure_platform CONSTANT SMALLINT := 17; v_type SMALLINT;
    v_formation_app_id UUID; v_branch_app_id UUID; BEGIN SELECT approval_type INTO v_type FROM approvals
        WHERE id = p_approval_id; IF NOT FOUND THEN RAISE EXCEPTION 'Onay kaydı bulunamadı: %', p_approval_id; END IF;
    IF v_type = c_apt_institution_formation THEN
        UPDATE institution_formation_applications SET institution_formation_application_status = 2,
            rejection_reason = 'Ortakların oyu ile reddedildi' WHERE internal_approval_id = p_approval_id
        AND institution_formation_application_status = 0;
        UPDATE wallet_holds SET wallet_hold_status = 1,  resolved_at = CURRENT_TIMESTAMP
        WHERE reference_id = ( SELECT id FROM institution_formation_applications WHERE internal_approval_id = p_approval_id )
            AND reference_type = 4 AND wallet_hold_status = 0;
    ELSIF v_type = c_apt_formation_platform THEN UPDATE institution_formation_applications SET institution_formation_application_status = 2,
        rejection_reason = 'Platform onayı ile reddedildi' WHERE external_approval_id = p_approval_id
          AND institution_formation_application_status = 0;
        UPDATE wallet_holds SET wallet_hold_status = 1, resolved_at = CURRENT_TIMESTAMP WHERE reference_id = (
            SELECT id FROM institution_formation_applications WHERE external_approval_id = p_approval_id )
            AND reference_type = 4 AND wallet_hold_status = 0;
    ELSIF v_type = c_apt_branch_opening THEN UPDATE institution_branch_applications
        SET institution_branch_application_status = 2, rejection_reason = 'Kurul oyu ile reddedildi'
        WHERE internal_approval_id = p_approval_id AND institution_branch_application_status = 0;
    ELSIF v_type = c_apt_branch_opening_platform THEN UPDATE institution_branch_applications
        SET institution_branch_application_status = 2, rejection_reason = 'Platform onayı ile reddedildi'
        WHERE external_approval_id = p_approval_id AND institution_branch_application_status = 0;
    ELSIF v_type = c_apt_partner_admission THEN UPDATE institution_partner_application_details
        SET is_open = FALSE WHERE approval_id = p_approval_id; UPDATE institution_capital_contributions
        SET institution_capital_contribution_status = c_contrib_cancelled, resolved_at = CURRENT_TIMESTAMP,
            resolution_notes = 'Ortaklık başvurusu reddedildi' WHERE approval_id = p_approval_id
            AND institution_capital_contribution_status = c_contrib_pending;
        UPDATE wallet_holds SET wallet_hold_status = 1, resolved_at = CURRENT_TIMESTAMP WHERE reference_id = p_approval_id
            AND reference_type = 4 AND wallet_hold_status = 0;
    ELSIF v_type = c_apt_partner_exit THEN UPDATE institution_partner_exit_details
        SET is_open = FALSE WHERE approval_id = p_approval_id;
    ELSIF v_type = c_apt_partner_exit_platform THEN UPDATE institution_partner_exit_details
        SET is_open = FALSE WHERE approval_id = p_approval_id;
    ELSIF v_type = 20 THEN UPDATE worker_institution_positions SET termination_internal_approval_id = NULL
        WHERE termination_internal_approval_id = p_approval_id;
    ELSIF v_type = 21 THEN UPDATE worker_institution_positions SET termination_external_approval_id = NULL
        WHERE termination_external_approval_id = p_approval_id;
    ELSIF v_type = c_apt_branch_closure THEN UPDATE institution_branch_closure_details
       SET is_open = FALSE WHERE internal_approval_id = p_approval_id;
    ELSIF v_type = 23 THEN UPDATE institution_branch_closure_details
       SET is_open = FALSE WHERE external_approval_id = p_approval_id;
    ELSIF v_type = 24 THEN UPDATE institution_branches SET suspension_approval_id = NULL
        WHERE suspension_approval_id = p_approval_id;
    ELSIF v_type = 25 THEN UPDATE institution_branches SET reactivation_approval_id = NULL
        WHERE reactivation_approval_id = p_approval_id;
    ELSIF v_type = c_apt_institution_closure THEN UPDATE institution_closure_applications
        SET institution_closure_application_status = 3,
            updated_at = CURRENT_TIMESTAMP WHERE approval_id = p_approval_id
            AND institution_closure_application_status IN (0, 1);
    ELSIF v_type = c_apt_institution_closure_platform THEN UPDATE institution_closure_applications
        SET institution_closure_application_status = 3,
            updated_at = CURRENT_TIMESTAMP WHERE approval_id = p_approval_id
            AND institution_closure_application_status IN (0, 1);
    ELSIF v_type = 18 THEN UPDATE institutions
       SET suspension_approval_id = NULL WHERE suspension_approval_id = p_approval_id;
    ELSIF v_type = 19 THEN UPDATE institutions SET reactivation_approval_id = NULL
     WHERE reactivation_approval_id = p_approval_id; END IF; END; $$ LANGUAGE plpgsql;

COMMIT;