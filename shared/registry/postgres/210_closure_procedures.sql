-- ============================================================================
-- 210_closure_procedures.sql
-- Şube ve kurum kesin kapanış (onaylı başvuru + temizlik + bakiye dağıtımı).
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- ŞUBE KESİN KAPANIŞ
CREATE OR REPLACE PROCEDURE sp_finalize_branch_closure( p_approval_id UUID, p_executed_by_user_id INTEGER ) LANGUAGE plpgsql AS $$ DECLARE
    c_appr_approved CONSTANT SMALLINT := 1;
    v_det    institution_branch_closure_details%ROWTYPE; v_status SMALLINT; v_active BOOLEAN; BEGIN
    SELECT * INTO v_det FROM institution_branch_closure_details WHERE approval_id = p_approval_id FOR UPDATE;
    IF NOT FOUND OR NOT v_det.is_open THEN RAISE EXCEPTION 'Açık şube kapatma başvurusu bulunamadı: %', p_approval_id; END IF;
    SELECT approval_status INTO v_status FROM approvals WHERE id = p_approval_id;
    IF v_status IS DISTINCT FROM c_appr_approved THEN
        RAISE EXCEPTION 'Başvuru henüz oy birliğiyle onaylanmamış veya reddedilmiş (durum: %)!', v_status; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_executed_by_user_id AND is_active) OR NOT EXISTS
        (SELECT 1 FROM institution_shareholders WHERE institution_id = v_det.institution_id AND user_id = p_executed_by_user_id
        AND is_active AND board_member) THEN RAISE EXCEPTION
        'Kesin kapanışı yalnızca kurumun aktif yönetim kurulu üyeleri yapabilir! user_id: %', p_executed_by_user_id; END IF;
    SELECT is_active INTO v_active FROM institution_branches WHERE id = v_det.branch_id FOR UPDATE;
    IF NOT FOUND OR NOT v_active THEN RAISE EXCEPTION 'Şube zaten kapalı veya bulunamadı: %', v_det.branch_id; END IF;
    PERFORM fn_assert_branch_clear_for_closure(v_det.branch_id);
    UPDATE institution_branches SET is_active = false, updated_at = CURRENT_TIMESTAMP WHERE id = v_det.branch_id;
    UPDATE production_schedules SET is_active = false, updated_at = CURRENT_TIMESTAMP
    WHERE branch_id = v_det.branch_id AND is_active;  UPDATE booking_availability_slots SET is_active = false
    WHERE branch_id = v_det.branch_id AND is_active; UPDATE institution_branch_closure_details
    SET is_open = FALSE, closed_at = CURRENT_TIMESTAMP WHERE approval_id = p_approval_id; END; $$;

-- KURUM KESİN KAPANIŞ
CREATE OR REPLACE PROCEDURE sp_finalize_institution_closure( p_application_id UUID, p_executed_by_user_id
    INTEGER ) LANGUAGE plpgsql AS $$ DECLARE
    c_closure_approved CONSTANT SMALLINT := 1;
    c_closure_completed CONSTANT SMALLINT := 2; c_wallet_user CONSTANT SMALLINT := 0;
    c_appr_approved CONSTANT SMALLINT := 1;
    c_wallet_closed CONSTANT SMALLINT := 2; c_tx_closure_dist CONSTANT SMALLINT := 11;
    c_wallet_close_reason_institution CONSTANT SMALLINT := 1;
    c_dist_cash CONSTANT SMALLINT := 0;
    c_comp_closed CONSTANT SMALLINT := 3;
    c_term_institution_closure CONSTANT SMALLINT := 7;
    c_lic_cancelled CONSTANT SMALLINT := 2; v_app institution_closure_applications%ROWTYPE; v_inst institutions%ROWTYPE;
    v_appr_st SMALLINT; v_voter_inst INTEGER; v_total_share NUMERIC(9, 8); v_n INTEGER; v_i INTEGER; v_decimals SMALLINT;
    v_left NUMERIC(18, 8); v_amt NUMERIC(18, 8); v_user_wallet UUID; v_tx_id UUID; v_tx_at TIMESTAMP WITH TIME ZONE;
    w RECORD; s RECORD; BEGIN SELECT * INTO v_app FROM institution_closure_applications WHERE id = p_application_id FOR UPDATE;
    IF v_app.external_approval_id IS NULL THEN RAISE EXCEPTION
    'Kapatma için dış onay (platform) henüz tamamlanmamış! external_approval_id NULL'; END IF;
    IF NOT EXISTS ( SELECT 1 FROM approvals WHERE id = v_app.external_approval_id AND approval_status = 1) THEN
    RAISE EXCEPTION 'Dış onay henüz ONAYLANMAMIŞ! external_approval_id: %', v_app.external_approval_id; END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Başvuru bulunamadı: %', p_application_id; END IF;
    IF v_app.institution_closure_application_status <> c_closure_approved THEN
        RAISE EXCEPTION 'Başvuru onaylı ve kapanış bekler durumda değil (durum: %)!',
         v_app.institution_closure_application_status; END IF; IF v_app.approval_id IS NULL THEN
        RAISE EXCEPTION 'Onay kaydı olmayan (otomatik) kapanış yolu henüz desteklenmiyor!'; END IF;
    SELECT approval_status, (request_data ->> 'voter_institution_id')::INTEGER INTO v_appr_st, v_voter_inst
    FROM approvals WHERE id = v_app.approval_id; IF v_appr_st IS DISTINCT FROM c_appr_approved THEN
        RAISE EXCEPTION 'Bağlı onay kaydı onaylı değil (durum: %)!', v_appr_st; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_executed_by_user_id AND is_active)
        OR NOT EXISTS (SELECT 1 FROM institution_shareholders WHERE institution_id = v_voter_inst
        AND user_id = p_executed_by_user_id AND is_active AND board_member) THEN
        RAISE EXCEPTION 'Kesin kapanışı yalnızca kararı veren kurulun aktif üyeleri yapabilir! user_id: %',
        p_executed_by_user_id; END IF; SELECT * INTO v_inst FROM institutions WHERE id = v_app.institution_id FOR UPDATE;
    IF NOT v_inst.is_active THEN RAISE EXCEPTION 'Kurum artık aktif değil: %', v_app.institution_id; END IF;
    PERFORM fn_assert_institution_clear_for_closure(v_app.institution_id);
    SELECT COALESCE(SUM(share_percentage), 0), count(*) INTO v_total_share, v_n
    FROM institution_shareholders WHERE institution_id = v_app.institution_id AND is_active;
    IF v_n = 0 OR v_total_share <= 0 THEN RAISE EXCEPTION
        'Dağıtılacak aktif ortak yok, kalan bakiyenin hedefi tanımlı değil (sahipsiz bakiye)! institution_id: %',
        v_app.institution_id; END IF;
    FOR w IN SELECT id, currency, balance FROM wallets WHERE institution_id = v_app.institution_id
        AND wallet_status <> c_wallet_closed AND balance > 0 ORDER BY currency FOR UPDATE LOOP
        v_decimals := fn_assert_valid_currency(w.currency); v_left := w.balance; v_i := 0;
        FOR s IN SELECT id AS shareholder_id, user_id, share_percentage FROM institution_shareholders
            WHERE institution_id = v_app.institution_id AND is_active ORDER BY share_percentage, id LOOP
            v_i := v_i + 1; IF v_i = v_n THEN v_amt := v_left;
            ELSE v_amt := LEAST(v_left, ROUND(w.balance * s.share_percentage / v_total_share, v_decimals));
            END IF; v_left := v_left - v_amt; IF v_amt > 0 THEN
                v_user_wallet := fn_get_or_create_user_wallet(s.user_id, c_wallet_user, w.currency);
                SELECT o_transaction_id, o_created_at INTO v_tx_id, v_tx_at
                FROM fn_wallet_post_transfer(w.id, v_user_wallet, p_executed_by_user_id, v_amt, w.currency, c_tx_closure_dist,
                jsonb_build_object('closure_application_id', p_application_id, 'shareholder_id', s.shareholder_id));
                INSERT INTO institution_closure_distribution_log (
                    institution_id, application_id, shareholder_id, user_id, distribution_type, currency,
                    distributed_amount, equity_percentage_at_closure, transaction_id, transaction_created_at) VALUES (
                    v_app.institution_id, p_application_id, s.shareholder_id, s.user_id, c_dist_cash, w.currency,
                    v_amt, s.share_percentage, v_tx_id, v_tx_at); END IF; END LOOP; END LOOP;
    UPDATE worker_institution_positions SET is_active = false, ended_at = CURRENT_TIMESTAMP,
    termination_type = c_term_institution_closure, terminated_by_user_id = p_executed_by_user_id,
        termination_reason = 'Kurum kapatma: ' || v_app.reason, updated_at = CURRENT_TIMESTAMP
    WHERE institution_id = v_app.institution_id AND is_active;
    UPDATE institution_shareholders SET is_active = false, share_percentage = 0, board_member = false, exited_at = CURRENT_TIMESTAMP,
        updated_at = CURRENT_TIMESTAMP WHERE institution_id = v_app.institution_id AND is_active;
    UPDATE wallets SET wallet_status = c_wallet_closed, closure_reason = c_wallet_close_reason_institution,
        closed_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE institution_id = v_app.institution_id AND wallet_status <> c_wallet_closed;
    UPDATE institution_branches SET is_active = false, updated_at = CURRENT_TIMESTAMP
    WHERE institution_id = v_app.institution_id AND is_active;
    UPDATE production_schedules SET is_active = false, updated_at = CURRENT_TIMESTAMP
    WHERE institution_id = v_app.institution_id AND is_active;
    UPDATE booking_availability_slots SET is_active = false
    WHERE institution_id = v_app.institution_id AND is_active;
    UPDATE listings SET is_active = false, updated_at = CURRENT_TIMESTAMP
    WHERE institution_id = v_app.institution_id AND is_active;
    UPDATE institution_licenses SET license_status = c_lic_cancelled, updated_at = CURRENT_TIMESTAMP
    WHERE institution_id = v_app.institution_id AND license_status IN (0, 1);
    UPDATE institutions SET is_active = false, compliance_status = c_comp_closed, updated_at = CURRENT_TIMESTAMP WHERE id = v_app.institution_id;
    UPDATE institution_closure_applications SET institution_closure_application_status = c_closure_completed,
    closed_at = CURRENT_TIMESTAMP  WHERE id = p_application_id; END; $$;

COMMIT;