-- ============================================================================
-- 208_worker_exit_procedures.sql
-- Çalışan çıkış: cüzdan sweep mutabakatı, tek yetkili sonlandırma,
-- kurul oylu sonlandırma başvurusu.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Cüzdan boşaltma sonrası inceleme (düzeltme tutarı taşınabilir)
CREATE OR REPLACE PROCEDURE sp_settle_worker_wallet_sweep( p_sweep_id UUID, p_reviewed_by_user_id INTEGER,
    p_adjustment_amount DECIMAL(18, 8) DEFAULT 0.00, p_notes TEXT DEFAULT NULL ) LANGUAGE plpgsql AS $$ DECLARE
    c_sweep_completed CONSTANT SMALLINT := 1; c_exit_kind_worker CONSTANT SMALLINT := 0; c_tx_sweep_adjustment CONSTANT SMALLINT := 21;
    v_sw institution_exit_wallet_sweeps%ROWTYPE; v_s institution_exit_settlements%ROWTYPE; v_decimals SMALLINT;
    v_inst_wallet UUID; v_tx_id UUID; v_tx_at TIMESTAMP WITH TIME ZONE; BEGIN
    SELECT * INTO v_sw FROM institution_exit_wallet_sweeps WHERE id = p_sweep_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Sweep kaydı bulunamadı: %', p_sweep_id; END IF;
    IF v_sw.sweep_status <> c_sweep_completed THEN
        RAISE EXCEPTION 'Yalnızca tamamlanmış boşaltma incelenebilir (durum: %)', v_sw.sweep_status; END IF;
    IF v_sw.reviewed_at IS NOT NULL THEN RAISE EXCEPTION 'Bu kayıt zaten incelenmiş: %', p_sweep_id; END IF;
    SELECT * INTO v_s FROM institution_exit_settlements WHERE id = v_sw.settlement_id;
    IF v_s.exit_kind <> c_exit_kind_worker THEN RAISE EXCEPTION 'Bu kayıt çalışan ayrılışına ait değil!'; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_reviewed_by_user_id AND is_active)
       OR NOT EXISTS (SELECT 1 FROM institution_shareholders WHERE institution_id = v_s.institution_id
           AND user_id = p_reviewed_by_user_id AND is_active AND board_member) THEN RAISE EXCEPTION
        'Mutabakatı yalnızca kurumun aktif yönetim kurulu üyeleri yapabilir! user_id: %, institution_id: %',
        p_reviewed_by_user_id, v_s.institution_id; END IF;
    IF p_reviewed_by_user_id = v_s.user_id THEN
        RAISE EXCEPTION 'Çıkar çatışması: Ayrılan kişi kendi cüzdan mutabakatını yapamaz!'; END IF;
    IF p_adjustment_amount IS NULL THEN RAISE EXCEPTION 'Düzeltme tutarı NULL olamaz (düzeltme yoksa 0 verin)!'; END IF;
    IF p_adjustment_amount <> 0 THEN
        IF COALESCE(btrim(p_notes), '') = '' THEN RAISE EXCEPTION 'Düzeltme yapılırken gerekçe (p_notes) zorunludur!'; END IF;
        v_decimals := fn_assert_valid_currency(v_sw.currency);
        IF p_adjustment_amount <> ROUND(p_adjustment_amount, v_decimals) THEN
            RAISE EXCEPTION 'Düzeltme tutarı para biriminin ondalık hassasiyetini aşıyor (% hane)', v_decimals; END IF;
        SELECT id INTO v_inst_wallet FROM wallets
        WHERE institution_id = v_s.institution_id AND currency = v_sw.currency AND wallet_status <> 2;
        IF NOT FOUND THEN RAISE EXCEPTION 'Kurumun % para biriminde cüzdanı yok!', v_sw.currency; END IF;
        IF p_adjustment_amount > 0 THEN SELECT o_transaction_id, o_created_at INTO v_tx_id, v_tx_at
            FROM fn_wallet_post_transfer(v_inst_wallet, v_sw.destination_wallet_id, p_reviewed_by_user_id,
                p_adjustment_amount, v_sw.currency, c_tx_sweep_adjustment,
                jsonb_build_object('sweep_id', p_sweep_id, 'settlement_id', v_sw.settlement_id));
        ELSE SELECT o_transaction_id, o_created_at INTO v_tx_id, v_tx_at
            FROM fn_wallet_post_transfer(v_sw.destination_wallet_id, v_inst_wallet, p_reviewed_by_user_id,
                -p_adjustment_amount, v_sw.currency, c_tx_sweep_adjustment,
                jsonb_build_object('sweep_id', p_sweep_id, 'settlement_id', v_sw.settlement_id)); END IF; END IF;
    UPDATE institution_exit_wallet_sweeps SET reviewed_by_user_id = p_reviewed_by_user_id, reviewed_at = CURRENT_TIMESTAMP,
        adjustment_amount = p_adjustment_amount, adjustment_transaction_id = v_tx_id,
        adjustment_transaction_created_at = v_tx_at, settlement_notes = p_notes WHERE id = p_sweep_id; END; $$;

-- TEK YETKİLİ SONLANDIRMA (kurul oyu yok)
CREATE OR REPLACE PROCEDURE sp_terminate_worker_position( p_position_id INTEGER, p_reason TEXT,
    p_initiated_by_user_id INTEGER ) LANGUAGE plpgsql AS $$ DECLARE
    c_pos_equity_partner CONSTANT SMALLINT := 2; c_pos_managing_partner CONSTANT SMALLINT := 3;
    c_term_voluntary CONSTANT SMALLINT := 0; c_term_forced CONSTANT SMALLINT := 1;
    c_exit_kind_worker CONSTANT SMALLINT := 0; c_settle_paid CONSTANT SMALLINT := 4; c_settlement_draft CONSTANT SMALLINT := 0;
    v_pos worker_institution_positions%ROWTYPE; v_country SMALLINT; v_term_type SMALLINT; v_other INTEGER;
    v_settlement_id UUID; v_blocked INTEGER; BEGIN
    IF COALESCE(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'Sonlandırma gerekçesi (reason) zorunludur.'; END IF;
    SELECT * INTO v_pos FROM worker_institution_positions WHERE id = p_position_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pozisyon bulunamadı: %', p_position_id; END IF;
    IF NOT v_pos.is_active THEN RAISE EXCEPTION 'Bu pozisyon zaten sonlandırılmış (ended_at: %).', v_pos.ended_at; END IF;
    IF v_pos.position_type IN (c_pos_equity_partner, c_pos_managing_partner) OR EXISTS (
        SELECT 1 FROM institution_shareholders WHERE institution_id = v_pos.institution_id
          AND user_id = v_pos.user_id AND is_active) THEN RAISE EXCEPTION
        'Ortaklık pozisyonları bu prosedürle sonlandırılamaz, ortak çıkış süreci kullanılmalıdır! position_id: %', p_position_id; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_initiated_by_user_id AND is_active) THEN
        RAISE EXCEPTION 'İşlemi başlatan kullanıcı bulunamadı veya aktif değil: %', p_initiated_by_user_id; END IF;
    IF p_initiated_by_user_id = v_pos.user_id THEN v_term_type := c_term_voluntary; ELSE
        IF NOT EXISTS (SELECT 1 FROM institution_shareholders WHERE institution_id = v_pos.institution_id
            AND user_id = p_initiated_by_user_id AND is_active AND board_member) THEN RAISE EXCEPTION
            'Bu pozisyonu yalnızca kurumun aktif yönetim kurulu üyesi veya pozisyonun sahibi sonlandırabilir! user_id: %, institution_id: %',
            p_initiated_by_user_id, v_pos.institution_id; END IF; v_term_type := c_term_forced; END IF;
    IF EXISTS (SELECT 1 FROM institution_exit_settlements WHERE institution_id = v_pos.institution_id
        AND user_id = v_pos.user_id AND exit_kind = c_exit_kind_worker AND settlement_status < c_settle_paid) THEN
        RAISE EXCEPTION 'Bu çalışan için sonuçlanmamış bir çıkış hesaplaşması zaten var! user_id: %', v_pos.user_id; END IF;
    SELECT CASE WHEN v_pos.branch_id IS NULL THEN i.country_code ELSE
        (SELECT b.country_code FROM institution_branches b WHERE b.id = v_pos.branch_id) END INTO v_country
    FROM institutions i WHERE i.id = v_pos.institution_id;
    UPDATE worker_institution_positions SET is_active = false, ended_at = CURRENT_TIMESTAMP,
        termination_type = v_term_type, terminated_by_user_id = p_initiated_by_user_id,
        termination_reason = p_reason, updated_at = CURRENT_TIMESTAMP WHERE id = p_position_id;
    INSERT INTO institution_exit_settlements (institution_id, user_id, exit_kind, governing_country_code, governing_region,
        position_id, currency, prepared_by_user_id, settlement_status) VALUES (v_pos.institution_id, v_pos.user_id,
        c_exit_kind_worker, v_country, 0, p_position_id, v_pos.currency, p_initiated_by_user_id, c_settlement_draft)
    RETURNING id INTO v_settlement_id;
    SELECT count(*) INTO v_other FROM worker_institution_positions WHERE user_id = v_pos.user_id AND is_active;
    IF v_other = 0 THEN v_blocked := fn_sweep_worker_wallet_to_user(v_settlement_id, p_initiated_by_user_id);
        IF v_blocked > 0 THEN RAISE NOTICE 'Çalışan cüzdanlarından % tanesi açık blokaj/emanet nedeniyle boşaltılamadı; fn_sweep_worker_wallet_to_user(%) sonradan tekrar çağrılmalı.',
            v_blocked, v_settlement_id; END IF; END IF; END; $$;
    COMMENT ON PROCEDURE sp_terminate_worker_position IS
    'Tek yetkili onayıyla (pozisyon sahibi = gönüllü, kurumun aktif kurul üyesi = zorunlu) maaşlı/komisyonlu çalışan pozisyonunu kapatır, taslak çıkış hesaplaşması açar: kullanıcının başka aktif bağı yoksa çalışan cüzdanlarını boşaltır. Kurul oyu gerekmez.';

-- KURUL OYLU SONLANDIRMA BAŞVURUSU
CREATE OR REPLACE PROCEDURE sp_open_worker_termination( p_position_id INTEGER, p_reason TEXT, p_initiated_by_user_id INTEGER,
    p_valid_days INTEGER DEFAULT 30 ) LANGUAGE plpgsql AS $$ DECLARE
    c_apt_worker_termination CONSTANT SMALLINT := 20; c_role_user CONSTANT SMALLINT := 0;
    c_pos_equity_partner CONSTANT SMALLINT := 2; c_pos_managing_partner CONSTANT SMALLINT := 3;
    c_term_voluntary CONSTANT SMALLINT := 0; c_term_forced CONSTANT SMALLINT := 1;
    v_pos worker_institution_positions%ROWTYPE; v_inst institutions%ROWTYPE; v_term_type SMALLINT; v_approval UUID;
    v_voters INTEGER; BEGIN IF COALESCE(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'Sonlandırma gerekçesi zorunludur.'; END IF;
    SELECT * INTO v_pos FROM worker_institution_positions WHERE id = p_position_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pozisyon bulunamadı: %', p_position_id; END IF;
    IF NOT v_pos.is_active THEN RAISE EXCEPTION 'Bu pozisyon zaten sonlandırılmış (ended_at: %).', v_pos.ended_at; END IF;
    IF v_pos.position_type IN (c_pos_equity_partner, c_pos_managing_partner) OR EXISTS ( SELECT 1 FROM institution_shareholders
        WHERE institution_id = v_pos.institution_id AND user_id = v_pos.user_id AND is_active ) THEN RAISE EXCEPTION
        'Ortaklık pozisyonları bu prosedürle sonlandırılamaz, ortak çıkış süreci kullanılmalıdır! position_id: %', p_position_id; END IF;
    SELECT * INTO v_inst FROM institutions WHERE id = v_pos.institution_id;
    IF NOT FOUND OR NOT v_inst.is_active THEN RAISE EXCEPTION 'Kurum bulunamadı veya aktif değil: %', v_pos.institution_id; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_initiated_by_user_id AND is_active) THEN
        RAISE EXCEPTION 'İşlemi başlatan kullanıcı bulunamadı veya aktif değil: %', p_initiated_by_user_id; END IF;
    IF p_initiated_by_user_id = v_pos.user_id THEN v_term_type := c_term_voluntary; ELSE
        IF NOT EXISTS (SELECT 1 FROM institution_shareholders WHERE institution_id = v_pos.institution_id
            AND user_id = p_initiated_by_user_id AND is_active AND board_member) THEN RAISE EXCEPTION
            'Bu pozisyonu yalnızca kurumun aktif yönetim kurulu üyesi veya pozisyonun sahibi sonlandırabilir! user_id: %, institution_id: %',
            p_initiated_by_user_id, v_pos.institution_id; END IF; v_term_type := c_term_forced; END IF;
    IF EXISTS ( SELECT 1 FROM approvals a WHERE a.approval_type = c_apt_worker_termination AND a.approval_status = 0
        AND (a.request_data->>'position_id')::int = p_position_id ) THEN
        RAISE EXCEPTION 'Bu pozisyon için bekleyen bir sonlandırma başvurusu var!'; END IF;
    INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold,
        request_data, expires_at) VALUES (p_initiated_by_user_id, c_role_user, c_apt_worker_termination,
        v_inst.board_approval_threshold, jsonb_build_object( 'position_id', p_position_id, 'institution_id', v_pos.institution_id,
            'worker_user_id', v_pos.user_id, 'termination_type', v_term_type, 'reason', p_reason ),
         CURRENT_TIMESTAMP + make_interval(days => p_valid_days)) RETURNING id INTO v_approval;
    IF v_term_type = c_term_voluntary THEN
        INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight)
        VALUES (v_approval, v_pos.user_id, 1, 1.0000); v_voters := 1; ELSE
        INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight) SELECT v_approval, user_id, 0, 1.0000
            FROM institution_shareholders WHERE institution_id = v_pos.institution_id AND is_active AND board_member;
        GET DIAGNOSTICS v_voters = ROW_COUNT; END IF;
    UPDATE approvals SET total_weight = v_voters WHERE id = v_approval;
    UPDATE worker_institution_positions SET termination_internal_approval_id = v_approval WHERE id = p_position_id;
    IF v_term_type = c_term_voluntary THEN INSERT INTO approval_votes (approval_id, voter_id, voter_type, vote, comment)
        VALUES (v_approval, v_pos.user_id, 1, true, 'İstifa, otomatik onay oyu'); END IF; END; $$;

COMMIT;