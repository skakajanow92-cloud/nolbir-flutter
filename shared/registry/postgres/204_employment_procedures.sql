-- ============================================================================
-- 204_employment_procedures.sql
-- İşe alım başvurusu kararı ve çalışan izin verme/geri alma.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Tek yetkili (yönetim kurulu üyesi) onayı ile karar verme
CREATE OR REPLACE PROCEDURE sp_decide_employment_application( 
    p_application_id UUID,
    p_reviewer_user_id INTEGER, 
    p_approve BOOLEAN, 
    p_review_note TEXT DEFAULT NULL ,
    p_preset_key VARCHAR(50) DEFAULT NULL ) 
LANGUAGE plpgsql AS $$ 
DECLARE
    c_app_pending  CONSTANT SMALLINT := 0; 
    c_app_approved CONSTANT SMALLINT := 1;
    c_app_rejected CONSTANT SMALLINT := 2; 
    c_wallet_worker CONSTANT SMALLINT := 2;
    c_perm_employment_review CONSTANT SMALLINT := 304;
    v_app institution_employment_applications%ROWTYPE; 
    v_inst_active BOOLEAN; 
    v_position_id INTEGER; 
    v_currency SMALLINT;
    v_is_authorized BOOLEAN := false; 
BEGIN  
    SELECT * INTO v_app FROM institution_employment_applications
        WHERE id = p_application_id FOR UPDATE; 
        IF NOT FOUND THEN RAISE EXCEPTION 'Başvuru bulunamadı!'; 
    END IF;
    IF v_app.institution_employment_application_status <> c_app_pending THEN
        RAISE EXCEPTION 'Bu başvuru zaten sonuçlanmış!'; 
    END IF;
    IF v_app.applicant_user_id = p_reviewer_user_id THEN
        RAISE EXCEPTION 'Kişi kendi başvurusu hakkında karar veremez!'; 
    END IF;
    IF EXISTS ( SELECT 1 FROM institution_shareholders 
        WHERE institution_id = v_app.institution_id
        AND user_id = p_reviewer_user_id AND board_member AND is_active ) 
        THEN v_is_authorized := true; 
    END IF;
    IF NOT v_is_authorized 
        THEN IF fn_user_has_permission( p_reviewer_user_id, v_app.institution_id,
        c_perm_employment_review ) 
        THEN v_is_authorized := true; 
        END IF; 
    END IF;
    IF NOT v_is_authorized THEN 
        RAISE EXCEPTION 'Bu başvuruyu sonuçlandırma yetkiniz yok! user_id: %, institution_id: %, gerekli yetki: EMPLOYMENT_APPLICATIONS_REVIEW',
            p_reviewer_user_id, v_app.institution_id; 
    END IF;
    IF NOT p_approve THEN 
        UPDATE institution_employment_applications
        SET institution_employment_application_status = c_app_rejected, 
            reviewed_by_user_id = p_reviewer_user_id,
            review_note = p_review_note, decided_at = CURRENT_TIMESTAMP 
            WHERE id = p_application_id; RETURN; 
        END IF;
    SELECT is_active 
        INTO v_inst_active FROM institutions WHERE id = v_app.institution_id;
        IF NOT COALESCE(v_inst_active, false) THEN 
            RAISE EXCEPTION 'Kurum aktif değil: %', v_app.institution_id; 
        END IF;
        IF NOT EXISTS 
            (SELECT 1 FROM users WHERE id = v_app.applicant_user_id AND is_active) 
            THEN RAISE EXCEPTION 'Başvuran kullanıcı aktif değil: %', 
            v_app.applicant_user_id; 
        END IF;
        IF EXISTS 
            (SELECT 1 FROM worker_institution_positions 
            WHERE user_id = v_app.applicant_user_id
            AND institution_id = v_app.institution_id AND is_active) 
            THEN RAISE EXCEPTION 'Başvuranın bu kurumda zaten aktif bir pozisyonu var!'; 
        END IF;
    v_currency := COALESCE(v_app.currency, 0);
    IF NOT EXISTS 
        (SELECT 1 FROM workers WHERE user_id = v_app.applicant_user_id) 
        THEN
        INSERT INTO workers (user_id, worker_name, is_verified)
        SELECT id, COALESCE(user_name, LEFT(full_name, 20)), true
        FROM users WHERE id = v_app.applicant_user_id; 
    ELSE
        UPDATE workers SET is_verified = true
        WHERE user_id = v_app.applicant_user_id AND is_verified = false; 
    END IF;
    PERFORM fn_get_or_create_user_wallet
        ( v_app.applicant_user_id, c_wallet_worker, v_currency );
    INSERT INTO worker_institution_positions 
        ( user_id, institution_id, position_type, monthly_salary,
        commission_rate, currency, is_active, preset_key ) VALUES (
        v_app.applicant_user_id, v_app.institution_id, v_app.position_type,
        v_app.proposed_monthly_salary, v_app.proposed_commission_rate,
        v_currency, true, p_preset_key ) 
        RETURNING id INTO v_position_id;
    UPDATE institution_employment_applications 
        SET institution_employment_application_status = c_app_approved,
        reviewed_by_user_id = p_reviewer_user_id, review_note = p_review_note, 
        resulting_position_id = v_position_id,
        decided_at = CURRENT_TIMESTAMP 
        WHERE id = p_application_id; 
END; $$;

-- YETKİ VERME (soft revoke, fiziksel silme yok)
CREATE OR REPLACE PROCEDURE sp_grant_worker_permission(
    p_position_id INTEGER,
    p_permission_id INTEGER,
    p_granted_by_user_id INTEGER ) 
LANGUAGE plpgsql AS $$ 
BEGIN 
    IF p_granted_by_user_id IS NULL THEN
        RAISE EXCEPTION 'Yetkiyi veren kullanıcı zorunludur!'; 
    END IF;
    INSERT INTO worker_position_permissions 
        (position_id, permission_id, granted_by_user_id)
        VALUES (p_position_id, p_permission_id, p_granted_by_user_id) 
        ON CONFLICT (position_id, permission_id) DO UPDATE
    SET is_active = true, revoked_at = NULL, 
        revoked_by_user_id = NULL,
        granted_by_user_id = EXCLUDED.granted_by_user_id, 
        granted_at = CURRENT_TIMESTAMP
    WHERE NOT worker_position_permissions.is_active; 
END; $$;

-- YETKİ GERİ ALMA
CREATE OR REPLACE PROCEDURE sp_revoke_worker_permission( 
    p_position_id INTEGER, 
    p_permission_id INTEGER,
    p_revoked_by_user_id  INTEGER) 
LANGUAGE plpgsql AS $$ 
DECLARE 
    v_institution_id INTEGER; 
    v_rows INTEGER; 
BEGIN
    SELECT institution_id INTO v_institution_id 
    FROM worker_institution_positions 
    WHERE id = p_position_id;
    IF NOT FOUND 
        THEN RAISE EXCEPTION 'Pozisyon bulunamadı! position_id: %', p_position_id;
    END IF; 
    IF NOT EXISTS ( SELECT 1 FROM institution_shareholders
        WHERE institution_id = v_institution_id 
        AND user_id = p_revoked_by_user_id 
        AND is_active AND board_member ) 
        THEN RAISE EXCEPTION 
            'Sadece kurumun aktif yönetim kurulu üyeleri yetki geri alabilir! user_id: %, institution_id: %',
            p_revoked_by_user_id, 
            v_institution_id; 
        END IF; 
    UPDATE worker_position_permissions
        SET is_active = false, 
        revoked_at = CURRENT_TIMESTAMP, 
        revoked_by_user_id = p_revoked_by_user_id
    WHERE position_id = p_position_id 
    AND permission_id = p_permission_id 
    AND is_active;
    GET DIAGNOSTICS v_rows = ROW_COUNT; 
    IF v_rows = 0 THEN RAISE EXCEPTION
        'Geri alınacak aktif bir yetki bulunamadı! position_id: %, permission_id: %', 
        p_position_id, p_permission_id; 
    END IF; 
END; $$;

COMMIT;