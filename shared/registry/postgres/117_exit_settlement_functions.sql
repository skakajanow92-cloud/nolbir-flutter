-- ============================================================================
-- 117_exit_settlement_functions.sql
-- Çalışan cüzdan boşaltma, işten çıkarma iç/dış onay provision.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- BÖLÜM 3: CÜZDAN BOŞALTMA YARDIMCI FONKSİYONU
CREATE OR REPLACE FUNCTION fn_sweep_worker_wallet_to_user(
    p_settlement_id UUID, p_executed_by_user_id INTEGER ) RETURNS INTEGER AS $$ DECLARE
    c_wallet_user CONSTANT SMALLINT := 0; c_wallet_worker CONSTANT SMALLINT := 2; c_wallet_closed CONSTANT SMALLINT := 2;
    c_wallet_close_reason_worker_end CONSTANT SMALLINT := 6;
    c_exit_kind_worker CONSTANT SMALLINT := 0;
    c_settle_paid CONSTANT SMALLINT := 4;
    c_sweep_completed CONSTANT SMALLINT := 1; c_sweep_blocked CONSTANT SMALLINT := 2;
    c_hold_active CONSTANT SMALLINT := 0; c_escrow_open CONSTANT SMALLINT := 0;
    c_tx_wallet_sweep CONSTANT SMALLINT := 10;
    v_s institution_exit_settlements%ROWTYPE; w RECORD; v_dest UUID; v_open INTEGER; v_blocked INTEGER := 0;
    v_sweep_id UUID; v_sweep_st SMALLINT; v_tx_id UUID; v_tx_at TIMESTAMP WITH TIME ZONE; BEGIN
    SELECT * INTO v_s FROM institution_exit_settlements WHERE id = p_settlement_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Hesaplaşma kaydı bulunamadı: %', p_settlement_id; END IF;
    IF v_s.exit_kind <> c_exit_kind_worker THEN
        RAISE EXCEPTION 'Çalışan cüzdan boşaltma yalnızca çalışan ayrılışı hesaplaşmasına bağlanabilir (exit_kind: %)', v_s.exit_kind; END IF;
    IF v_s.settlement_status >= c_settle_paid THEN
        RAISE EXCEPTION 'Hesaplaşma kapanmış, cüzdan boşaltılamaz (durum: %)', v_s.settlement_status; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_executed_by_user_id AND is_active) THEN
        RAISE EXCEPTION 'İşlemi yapan kullanıcı bulunamadı veya aktif değil: %', p_executed_by_user_id; END IF;
    IF EXISTS (SELECT 1 FROM worker_institution_positions WHERE user_id = v_s.user_id AND is_active) THEN
        RAISE EXCEPTION 'Kullanıcının hâlâ aktif bir pozisyonu var, çalışan cüzdanı boşaltılamaz! user_id: %', v_s.user_id; END IF;
    FOR w IN SELECT id, currency, balance FROM wallets
        WHERE user_id = v_s.user_id AND wallet_type = c_wallet_worker AND wallet_status <> c_wallet_closed
        ORDER BY currency FOR UPDATE LOOP
        SELECT id, sweep_status INTO v_sweep_id, v_sweep_st FROM institution_exit_wallet_sweeps
        WHERE settlement_id = p_settlement_id AND source_wallet_id = w.id FOR UPDATE;
        IF v_sweep_st = c_sweep_completed AND w.balance > 0 THEN
            RAISE EXCEPTION 'Boşaltılmış çalışan cüzdanına sonradan bakiye gelmiş, elle incelenmeli! wallet_id: %', w.id; END IF;
        SELECT (SELECT count(*) FROM wallet_holds WHERE wallet_id = w.id AND wallet_hold_status = c_hold_active)
             + (SELECT count(*) FROM escrow_records WHERE escrow_status = c_escrow_open
                  AND (payer_wallet_id = w.id OR payee_wallet_id = w.id)) INTO v_open;
        IF v_open > 0 THEN v_blocked := v_blocked + 1; IF w.balance > 0 THEN
                v_dest := fn_get_or_create_user_wallet(v_s.user_id, c_wallet_user, w.currency);
                IF v_sweep_id IS NULL THEN
                    INSERT INTO institution_exit_wallet_sweeps (settlement_id, source_wallet_id, source_wallet_type,
                        destination_wallet_id, destination_wallet_type, currency, swept_amount, sweep_status)
                    VALUES (p_settlement_id, w.id, c_wallet_worker, v_dest, c_wallet_user, w.currency, w.balance, c_sweep_blocked);
                ELSE UPDATE institution_exit_wallet_sweeps SET swept_amount = w.balance WHERE id = v_sweep_id; END IF;
            END IF; CONTINUE; END IF;
        IF w.balance > 0 THEN v_dest := fn_get_or_create_user_wallet(v_s.user_id, c_wallet_user, w.currency);
            SELECT o_transaction_id, o_created_at INTO v_tx_id, v_tx_at FROM fn_wallet_post_transfer(
                w.id, v_dest, p_executed_by_user_id, w.balance, w.currency, c_tx_wallet_sweep,
                jsonb_build_object('exit_settlement_id', p_settlement_id, 'position_user_id', v_s.user_id));
            IF v_sweep_id IS NULL THEN
                INSERT INTO institution_exit_wallet_sweeps (settlement_id, source_wallet_id, source_wallet_type,
                    destination_wallet_id, destination_wallet_type, currency, swept_amount, sweep_status,
                    transaction_id, transaction_created_at, completed_at)
                VALUES (p_settlement_id, w.id, c_wallet_worker, v_dest, c_wallet_user, w.currency, w.balance,
                    c_sweep_completed, v_tx_id, v_tx_at, CURRENT_TIMESTAMP);
            ELSE UPDATE institution_exit_wallet_sweeps SET swept_amount = w.balance, sweep_status = c_sweep_completed,
                    destination_wallet_id = v_dest, transaction_id = v_tx_id, transaction_created_at = v_tx_at,
                    completed_at = CURRENT_TIMESTAMP WHERE id = v_sweep_id; END IF; END IF;
        UPDATE wallets SET wallet_status = c_wallet_closed, closure_reason = c_wallet_close_reason_worker_end,
            closed_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP WHERE id = w.id; END LOOP;
    RETURN v_blocked; END; $$ LANGUAGE plpgsql;
COMMENT ON FUNCTION fn_sweep_worker_wallet_to_user IS
 'Çalışan ayrılış hesaplaşmasına bağlı olarak, kullanıcının SON aktif pozisyonu bittikten sonra çalışan cüzdanlarını kesintisiz kullanıcı cüzdanına boşaltır ve kapatır. Açık blokaj/emanet varsa o cüzdanı engelli işaretler (tekrar çağrılabilir). Düzeltme sonradan sp_settle_worker_wallet_sweep ile yapılır.';

-- İşten çıkarma — iç onay provision: dış onay aç
CREATE OR REPLACE FUNCTION fn_provision_worker_termination_internal( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    c_apt_platform_approval CONSTANT SMALLINT := 21; c_role_user CONSTANT SMALLINT := 0; v_position_id INTEGER;
    v_institution_id INTEGER; v_worker_user_id INTEGER; v_platform_inst_id INTEGER; v_external_approval UUID;
    v_voters INTEGER; v_inst_active BOOLEAN; BEGIN SELECT (request_data->>'position_id')::int,
        (request_data->>'institution_id')::int, (request_data->>'worker_user_id')::int
    INTO v_position_id, v_institution_id, v_worker_user_id FROM approvals WHERE id = p_approval_id;
    IF v_position_id IS NULL THEN RAISE EXCEPTION 'Position ID bulunamadı (approval: %)', p_approval_id; END IF;
    SELECT is_active INTO v_inst_active FROM worker_institution_positions WHERE id = v_position_id;
    IF NOT COALESCE(v_inst_active, false) THEN
        RAISE EXCEPTION 'Pozisyon artık aktif değil (position_id: %)', v_position_id; END IF;
    SELECT i.id INTO v_platform_inst_id FROM institutions i JOIN institution_licenses l ON l.institution_id = i.id
        WHERE l.license_type = 0 AND l.license_status = 0 AND i.is_active LIMIT 1;
    IF v_platform_inst_id IS NULL THEN RAISE EXCEPTION 'Platform kurumu yok'; END IF;
    INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold, request_data, expires_at)
    VALUES (v_worker_user_id, c_role_user, c_apt_platform_approval, 0.5000, jsonb_build_object( 'position_id', v_position_id,
        'institution_id', v_institution_id, 'worker_user_id', v_worker_user_id, 'internal_approval_id', p_approval_id),
        CURRENT_TIMESTAMP + INTERVAL '14 days') RETURNING id INTO v_external_approval;
    INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight)
    SELECT v_external_approval, s.user_id, 0, 1.0000 FROM institution_shareholders s
    WHERE s.institution_id = v_platform_inst_id AND s.is_active AND s.board_member;
    SELECT count(*) INTO v_voters FROM approval_eligible_voters WHERE approval_id = v_external_approval;
    UPDATE approvals SET total_weight = v_voters WHERE id = v_external_approval;
    UPDATE worker_institution_positions SET termination_external_approval_id = v_external_approval
    WHERE id = v_position_id; END; $$ LANGUAGE plpgsql;

-- İşten çıkarma — dış onay provision: pozisyonu sonlandır, hesaplaşma aç, cüzdan boşalt
CREATE OR REPLACE FUNCTION fn_provision_worker_termination_external( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    c_pos_equity_partner CONSTANT SMALLINT := 2; c_pos_managing_partner CONSTANT SMALLINT := 3;
    c_term_voluntary CONSTANT SMALLINT := 0; c_term_forced CONSTANT SMALLINT := 1;
    c_exit_kind_worker CONSTANT SMALLINT := 0; c_settle_paid CONSTANT SMALLINT := 4;
    c_settlement_draft CONSTANT SMALLINT := 0; c_exit_settlement_draft CONSTANT SMALLINT := 0;
    v_position_id INTEGER; v_institution_id INTEGER; v_worker_user_id INTEGER; v_term_type SMALLINT;
    v_reason TEXT; v_pos worker_institution_positions%ROWTYPE; v_country SMALLINT; v_settlement_id UUID;
    v_blocked INTEGER; v_other INTEGER; v_initiator INTEGER; BEGIN
    SELECT (request_data->>'position_id')::int, (request_data->>'institution_id')::int,
        (request_data->>'worker_user_id')::int, (request_data->>'termination_type')::smallint, request_data->>'reason'
        INTO v_position_id, v_institution_id, v_worker_user_id, v_term_type, v_reason FROM approvals WHERE id = p_approval_id;
    IF v_position_id IS NULL THEN RAISE EXCEPTION 'Position ID bulunamadı (approval: %)', p_approval_id; END IF;
    SELECT * INTO v_pos FROM worker_institution_positions WHERE id = v_position_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pozisyon bulunamadı: %', v_position_id; END IF;
    IF NOT v_pos.is_active THEN RAISE EXCEPTION 'Bu pozisyon zaten sonlandırılmış (ended_at: %)', v_pos.ended_at; END IF;
    SELECT requester_root_id INTO v_initiator FROM approvals WHERE id = p_approval_id;
    IF EXISTS (SELECT 1 FROM institution_exit_settlements WHERE institution_id = v_institution_id AND user_id = v_worker_user_id
        AND exit_kind = c_exit_kind_worker AND settlement_status < c_settle_paid) THEN
        RAISE EXCEPTION 'Bu çalışan için sonuçlanmamış bir çıkış hesaplaşması zaten var! user_id: %', v_worker_user_id; END IF;
    SELECT CASE WHEN v_pos.branch_id IS NULL THEN i.country_code
        ELSE (SELECT b.country_code FROM institution_branches b WHERE b.id = v_pos.branch_id) END INTO v_country
        FROM institutions i WHERE i.id = v_institution_id;
    UPDATE worker_institution_positions SET is_active = false, ended_at = CURRENT_TIMESTAMP,
        termination_type = v_term_type, terminated_by_user_id = v_initiator,
        termination_reason = v_reason, updated_at = CURRENT_TIMESTAMP WHERE id = v_position_id;
    INSERT INTO institution_exit_settlements ( institution_id, user_id, exit_kind, governing_country_code, governing_region,
        position_id, currency, prepared_by_user_id, settlement_status ) VALUES ( v_institution_id, v_worker_user_id,
        c_exit_kind_worker, v_country, 0, v_position_id, v_pos.currency, v_initiator, c_settlement_draft )
    RETURNING id INTO v_settlement_id;
    SELECT count(*) INTO v_other FROM worker_institution_positions WHERE user_id = v_worker_user_id AND is_active;
    IF v_other = 0 THEN v_blocked := fn_sweep_worker_wallet_to_user(v_settlement_id, v_initiator);
        IF v_blocked > 0 THEN RAISE NOTICE
        'Çalışan cüzdanlarından % tanesi açık blokaj/emanet nedeniyle boşaltılamadı; fn_sweep_worker_wallet_to_user(%) sonradan tekrar çağrılmalı.',
        v_blocked, v_settlement_id; END IF; END IF; END; $$ LANGUAGE plpgsql;

COMMIT;