-- ============================================================================
-- 116_partner_functions.sql
-- Ortaklık başvurusu açma, kabul provision, ortak çıkış başvurusu açma,
-- iç/dış onay provision.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Başvuru açar: onay kaydı + dondurulmuş seçmen listesi + bekleyen katkı satırları + detay
CREATE OR REPLACE FUNCTION fn_open_partner_application( p_institution_id INTEGER, p_applicant_user_id INTEGER,
    p_application_kind  SMALLINT,
    p_position_type     SMALLINT,
    p_currency          SMALLINT,
    p_company_value     NUMERIC(18,8),
    p_contributions     JSONB, p_motivation TEXT DEFAULT NULL, p_valid_days INTEGER DEFAULT 30 ) RETURNS UUID AS $$ DECLARE
    c_apt_partner_admission CONSTANT SMALLINT := 4;
    c_role_user CONSTANT SMALLINT := 0; c_wallet_user CONSTANT SMALLINT := 0; c_contrib_cash CONSTANT SMALLINT := 0;
    c_contrib_asset CONSTANT SMALLINT := 1; v_inst institutions%ROWTYPE; v_is_sh BOOLEAN; v_approval UUID; v_voters INTEGER;
    v_total NUMERIC(18,8) := 0; v_elem JSONB; v_type SMALLINT; v_cash NUMERIC(18,8); v_cash_cur SMALLINT; v_asset_id UUID;
    v_val_id UUID; v_val_amt NUMERIC(18,8); v_val_cur SMALLINT; v_val_asset UUID; v_value NUMERIC(18,8); BEGIN
    SELECT * INTO v_inst FROM institutions WHERE id = p_institution_id FOR UPDATE;
    IF NOT FOUND OR NOT v_inst.is_active THEN
        RAISE EXCEPTION 'Kurum bulunamadı veya aktif değil: %', p_institution_id; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_applicant_user_id AND is_active) THEN
        RAISE EXCEPTION 'Başvuran kullanıcı bulunamadı veya aktif değil: %', p_applicant_user_id; END IF;
    IF p_company_value IS NULL OR p_company_value < 0 THEN RAISE EXCEPTION 'Şirket değeri negatif olamaz!'; END IF;
    IF jsonb_typeof(p_contributions) <> 'array' OR jsonb_array_length(p_contributions) = 0 THEN
        RAISE EXCEPTION 'En az bir sermaye katkısı gerekli!'; END IF;
    IF NOT ((p_application_kind = 0 AND p_position_type IN (2, 3)) OR (p_application_kind = 1 AND p_position_type IS NULL)) THEN
        RAISE EXCEPTION 'Başvuru türü ile pozisyon türü uyuşmuyor!'; END IF;
    SELECT EXISTS (SELECT 1 FROM institution_shareholders
        WHERE institution_id = p_institution_id AND user_id = p_applicant_user_id AND is_active)
      INTO v_is_sh; IF p_application_kind = 0 AND v_is_sh THEN RAISE EXCEPTION 'Başvuran zaten bu kurumun aktif ortağı!';
    END IF; IF p_application_kind = 1 AND NOT v_is_sh THEN
        RAISE EXCEPTION 'Sermaye artırımı için başvuranın aktif ortak olması gerekir!'; END IF;
    IF EXISTS (SELECT 1 FROM institution_partner_application_details WHERE institution_id = p_institution_id AND is_open) THEN
        RAISE EXCEPTION 'Bu kurumda sonuçlanmamış başka bir ortaklık başvurusu var!'; END IF;
    IF EXISTS (SELECT 1 FROM institution_partner_exit_details WHERE institution_id = p_institution_id AND is_open) THEN
        RAISE EXCEPTION 'Bu kurumda sonuçlanmamış bir ortak çıkış başvurusu var!'; END IF;
    INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold, request_data, expires_at)
    VALUES (p_applicant_user_id, c_role_user, c_apt_partner_admission, v_inst.board_approval_threshold,
            jsonb_build_object('institution_id', p_institution_id, 'application_kind', p_application_kind),
            CURRENT_TIMESTAMP + make_interval(days => p_valid_days)) RETURNING id INTO v_approval;
    FOR v_elem IN SELECT value FROM jsonb_array_elements(p_contributions) LOOP v_type := (v_elem ->> 'type')::SMALLINT;
        IF v_type = c_contrib_cash THEN v_cash     := (v_elem ->> 'cash_amount')::NUMERIC;
            v_cash_cur := COALESCE((v_elem ->> 'cash_currency')::SMALLINT, p_currency);
            IF v_cash IS NULL OR v_cash <= 0 THEN RAISE EXCEPTION 'Nakit katkı tutarı geçersiz!'; END IF;
            IF v_cash_cur <> p_currency THEN
                RAISE EXCEPTION 'Nakit katkı para birimi başvuru para biriminden farklı olamaz (çevrim kuralı yok)!'; END IF;
            IF NOT EXISTS (SELECT 1 FROM wallets WHERE user_id = p_applicant_user_id AND wallet_type = c_wallet_user
                           AND currency = v_cash_cur AND wallet_status <> 2 AND balance >= v_cash) THEN
                RAISE EXCEPTION 'Başvuranın cüzdan bakiyesi nakit katkı için yetersiz!'; END IF; v_value := v_cash;
            INSERT INTO institution_capital_contributions ( institution_id, contributor_user_id, approval_id, contribution_type,
                cash_amount, cash_currency, contribution_value, valuation_currency)
            VALUES (p_institution_id, p_applicant_user_id, v_approval, c_contrib_cash, v_cash, v_cash_cur, v_value, p_currency);
        ELSIF v_type = c_contrib_asset THEN v_asset_id := (v_elem ->> 'fixed_asset_id')::UUID;
            v_val_id   := (v_elem ->> 'valuation_id')::UUID;
            SELECT valuation_amount, currency, fixed_asset_id INTO v_val_amt, v_val_cur, v_val_asset
            FROM fixed_asset_valuations WHERE id = v_val_id; IF NOT FOUND OR v_val_asset <> v_asset_id THEN
                RAISE EXCEPTION 'Değerleme bu varlığa ait değil!'; END IF; IF v_val_cur <> p_currency THEN
                RAISE EXCEPTION 'Değerleme para birimi başvuru para biriminden farklı olamaz (çevrim kuralı yok)!'; END IF;
            IF NOT EXISTS (SELECT 1 FROM fixed_assets WHERE id = v_asset_id AND owner_user_id = p_applicant_user_id AND is_active) THEN
                RAISE EXCEPTION 'Varlık başvuranın kişisel malı değil veya aktif değil: %', v_asset_id; END IF;
            v_value := v_val_amt; INSERT INTO institution_capital_contributions (
                institution_id, contributor_user_id, approval_id, contribution_type,
                fixed_asset_id, valuation_id, contribution_value, valuation_currency)
            VALUES (p_institution_id, p_applicant_user_id, v_approval, c_contrib_asset,
                    v_asset_id, v_val_id, v_value, p_currency); ELSE RAISE EXCEPTION 'Bilinmeyen katkı türü: %', v_type; END IF;
        v_total := v_total + v_value; END LOOP;
    INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight)
    SELECT v_approval, user_id, 0, 1.0000 FROM institution_shareholders
    WHERE institution_id = p_institution_id AND is_active AND board_member
      AND user_id <> p_applicant_user_id; GET DIAGNOSTICS v_voters = ROW_COUNT;
    IF v_voters = 0 THEN INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight)
        SELECT v_approval, user_id, 0, 1.0000 FROM institution_shareholders
        WHERE institution_id = p_institution_id AND is_active AND board_member AND user_id = p_applicant_user_id;
        GET DIAGNOSTICS v_voters = ROW_COUNT; END IF; IF v_voters = 0 THEN RAISE EXCEPTION
        'Kurumda başvuran dışında oy kullanabilecek yönetim kurulu üyesi yok! institution_id: %', p_institution_id;
    END IF; UPDATE approvals SET total_weight = v_voters WHERE id = v_approval;
    INSERT INTO institution_partner_application_details ( approval_id, institution_id, offered_total_value, currency,
        company_value_snapshot, motivation_text, application_kind, position_type) VALUES (v_approval, p_institution_id,
        v_total, p_currency, p_company_value, p_motivation, p_application_kind, p_position_type);
    RETURN v_approval; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_provision_partner_admission( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    c_wallet_user     CONSTANT SMALLINT := 0; c_wallet_worker   CONSTANT SMALLINT := 2;
    c_contrib_active  CONSTANT SMALLINT := 1; c_tx_capital      CONSTANT SMALLINT := 20;
    c_contrib_cash    CONSTANT SMALLINT := 0; c_contrib_pending CONSTANT SMALLINT := 0;
    v_det         institution_partner_application_details%ROWTYPE; v_inst        institutions%ROWTYPE;
    v_applicant   INTEGER; v_denom       NUMERIC(18,8); v_pending     NUMERIC(18,8); v_others_sum  NUMERIC(9,8);
    v_new_share   NUMERIC(9,8); v_sh_id       INTEGER; v_old_share   NUMERIC(9,8); v_worker_id   INTEGER;
    v_user_wal    UUID; v_inst_wal    UUID;
    v_hold_id     UUID; v_hold_wallet UUID;
    v_tx_id UUID; v_tx_at TIMESTAMPTZ; r_c RECORD; BEGIN
    SELECT * INTO v_det FROM institution_partner_application_details
        WHERE approval_id = p_approval_id FOR UPDATE; IF NOT FOUND OR NOT v_det.is_open THEN
        RAISE EXCEPTION 'Açık ortaklık başvurusu bulunamadı: %', p_approval_id; END IF;
    SELECT requester_root_id INTO v_applicant FROM approvals WHERE id = p_approval_id;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = v_applicant AND is_active) THEN
        RAISE EXCEPTION 'Başvuran kullanıcı artık aktif değil, ortaklık uygulanamaz! user_id: %', v_applicant; END IF;
    SELECT * INTO v_inst FROM institutions WHERE id = v_det.institution_id FOR UPDATE;
    IF NOT v_inst.is_active THEN RAISE EXCEPTION 'Kurum aktif değil: %', v_det.institution_id; END IF;
    SELECT COALESCE(SUM(contribution_value), 0) INTO v_pending FROM institution_capital_contributions
        WHERE approval_id = p_approval_id AND institution_capital_contribution_status = c_contrib_pending;
    IF v_pending <= 0 OR v_pending <> v_det.offered_total_value THEN RAISE EXCEPTION
        'Bekleyen katkı toplamı başvurudaki teklif edilen değerle uyuşmuyor! (katkı: %, teklif: %)',
        v_pending, v_det.offered_total_value; END IF;
    v_denom := v_det.company_value_snapshot + v_det.offered_total_value; IF EXISTS (
        SELECT 1 FROM institution_shareholders WHERE institution_id = v_det.institution_id
            AND is_active AND user_id <> v_applicant AND ROUND(share_percentage * v_det.company_value_snapshot / v_denom, 8) <= 0
    ) THEN RAISE EXCEPTION 'Seyreltme sonucu bir ortağın hissesi sıfıra iniyor, başvuru uygulanamaz (şirket değeri çok düşük)!'; END IF;
    SELECT COALESCE(share_percentage, 0) INTO v_old_share FROM institution_shareholders
        WHERE institution_id = v_det.institution_id AND user_id = v_applicant AND is_active;
    UPDATE institution_shareholders SET share_percentage = ROUND(share_percentage * v_det.company_value_snapshot / v_denom, 8),
        updated_at = CURRENT_TIMESTAMP WHERE institution_id = v_det.institution_id AND is_active AND user_id <> v_applicant;
    SELECT COALESCE(SUM(share_percentage), 0) INTO v_others_sum FROM institution_shareholders
        WHERE institution_id = v_det.institution_id AND is_active AND user_id <> v_applicant;
    v_new_share := LEAST( 1 - v_others_sum, ROUND(COALESCE(v_old_share, 0) * v_det.company_value_snapshot / v_denom, 8)
        + v_det.projected_equity_percentage ); IF v_new_share <= 0 THEN
        RAISE EXCEPTION 'Başvuranın hesaplanan hissesi geçersiz (%)!', v_new_share; END IF;
    IF v_det.application_kind = 0 THEN
        INSERT INTO institution_shareholders (institution_id, user_id, share_percentage, partner_type,
            board_member, is_active) VALUES (v_det.institution_id, v_applicant, v_new_share, v_det.position_type, true, true)
        RETURNING id INTO v_sh_id;
        SELECT id INTO v_worker_id FROM workers WHERE user_id = v_applicant;
        IF NOT FOUND THEN INSERT INTO workers (user_id, worker_name, is_verified)
            SELECT id, COALESCE(user_name, LEFT(full_name, 20)), true FROM users WHERE id = v_applicant; ELSE
            UPDATE workers SET is_verified = true WHERE user_id = v_applicant AND is_verified = false; END IF;
        PERFORM fn_get_or_create_user_wallet( v_applicant, c_wallet_worker, v_inst.currency);
        INSERT INTO worker_institution_positions (user_id, institution_id, position_type, is_active) VALUES
            (v_applicant, v_det.institution_id, v_det.position_type, true) ON CONFLICT (user_id, institution_id)
            WHERE is_active = true DO UPDATE SET position_type = EXCLUDED.position_type, updated_at = CURRENT_TIMESTAMP; ELSE
        UPDATE institution_shareholders SET share_percentage = v_new_share, updated_at = CURRENT_TIMESTAMP
            WHERE institution_id = v_det.institution_id AND user_id = v_applicant AND is_active RETURNING id INTO v_sh_id;
        IF v_sh_id IS NULL THEN RAISE EXCEPTION 'Sermaye artırımı için aktif ortaklık kaydı bulunamadı!'; END IF; END IF;
    SELECT id, wallet_id INTO v_hold_id, v_hold_wallet FROM wallet_holds WHERE reference_id = p_approval_id
       AND reference_type = 4 AND wallet_hold_status = 0 FOR UPDATE;
    UPDATE wallet_holds SET wallet_hold_status = 2,
        resolved_at = CURRENT_TIMESTAMP WHERE reference_id = p_approval_id AND reference_type = 4 AND wallet_hold_status = 0;
    FOR r_c IN SELECT * FROM institution_capital_contributions WHERE approval_id = p_approval_id
        AND institution_capital_contribution_status = c_contrib_pending ORDER BY id LOOP
        IF r_c.contribution_type = c_contrib_cash THEN
        SELECT id INTO v_user_wal FROM wallets WHERE user_id = v_applicant AND wallet_type = c_wallet_user
            AND currency = r_c.cash_currency AND wallet_status <> 2; IF NOT FOUND THEN
                RAISE EXCEPTION 'Başvuranın % cüzdanı yok', r_c.cash_currency; END IF;
            SELECT id INTO v_inst_wal FROM wallets WHERE institution_id = v_det.institution_id
               AND currency = r_c.cash_currency AND wallet_status <> 2; IF NOT FOUND THEN
                RAISE EXCEPTION 'Kurumun % cüzdanı yok', r_c.cash_currency; END IF;
            SELECT o_transaction_id, o_created_at INTO v_tx_id, v_tx_at FROM fn_wallet_post_transfer(
                v_user_wal, v_inst_wal, v_applicant, r_c.cash_amount, r_c.cash_currency, c_tx_capital,
                  jsonb_build_object('approval_id', p_approval_id, 'contribution_id', r_c.id)); ELSE
            UPDATE fixed_assets SET owner_institution_id = v_det.institution_id, owner_user_id = NULL,
                updated_at = CURRENT_TIMESTAMP WHERE id = r_c.fixed_asset_id AND owner_user_id = v_applicant AND is_active;
            IF NOT FOUND THEN RAISE EXCEPTION 'Varlık artık başvuranın kişisel malı değil: %', r_c.fixed_asset_id; END IF; END IF;
        UPDATE institution_capital_contributions SET institution_capital_contribution_status = c_contrib_active
            WHERE id = r_c.id; END LOOP;
    UPDATE institution_partner_application_details SET is_open = FALSE, resulting_shareholder_id = v_sh_id
        WHERE approval_id = p_approval_id; END; $$ LANGUAGE plpgsql;

-- ORTAK ÇIKIŞ BAŞVURUSU
CREATE OR REPLACE FUNCTION fn_open_partner_exit( p_institution_id INTEGER, p_shareholder_id INTEGER,
    p_initiated_by_user_id INTEGER, p_redistribution_mode SMALLINT, p_reason TEXT,
    p_valid_days INTEGER DEFAULT 30 ) RETURNS UUID AS $$ DECLARE c_apt_partner_exit CONSTANT SMALLINT := 5;
    c_role_user CONSTANT SMALLINT := 0; c_exit_voluntary CONSTANT SMALLINT := 0; c_exit_forced CONSTANT SMALLINT := 1;
    v_inst institutions%ROWTYPE; v_sh institution_shareholders%ROWTYPE; v_exit_type SMALLINT; v_active INTEGER;
    v_other_board INTEGER; v_approval UUID; v_voters INTEGER; BEGIN IF COALESCE(btrim(p_reason), '') = '' THEN
        RAISE EXCEPTION 'Çıkış gerekçesi zorunludur!'; END IF;
    IF p_redistribution_mode NOT IN (0, 1) THEN RAISE EXCEPTION 'Geçersiz pay dağıtım modu: %', p_redistribution_mode; END IF;
    SELECT * INTO v_inst FROM institutions WHERE id = p_institution_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Kurum bulunamadı: %', p_institution_id; END IF;
    SELECT * INTO v_sh FROM institution_shareholders WHERE id = p_shareholder_id AND institution_id = p_institution_id AND is_active;
    IF NOT FOUND THEN RAISE EXCEPTION 'Kurumda aktif ortak kaydı bulunamadı! shareholder_id: %', p_shareholder_id; END IF;
    IF EXISTS (SELECT 1 FROM institution_partner_exit_details WHERE shareholder_id = p_shareholder_id AND is_open)
        THEN RAISE EXCEPTION 'Bu ortak için sonuçlanmamış bir çıkış başvurusu var!'; END IF;
    IF EXISTS (SELECT 1 FROM institution_partner_application_details WHERE institution_id = p_institution_id
        AND is_open) THEN RAISE EXCEPTION 'Kurumda sonuçlanmamış bir ortaklık başvurusu varken çıkış başvurusu açılamaz!'; END IF;
    SELECT count(*) INTO v_active FROM institution_shareholders WHERE institution_id = p_institution_id AND is_active;
    IF v_active <= 1 THEN RAISE EXCEPTION 'Kurumun tek aktif ortağı ayrılamaz, kurum kapatma başvurusu kullanılmalıdır! institution_id: %',
        p_institution_id; END IF; SELECT count(*) INTO v_other_board FROM institution_shareholders
    WHERE institution_id = p_institution_id AND is_active AND board_member AND id <> p_shareholder_id;
    IF v_other_board = 0 THEN RAISE EXCEPTION 'Çıkıştan sonra kurulda aktif üye kalmıyor; önce başka bir ortak kurul üyesi yapılmalıdır! institution_id: %',
        p_institution_id; END IF; IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_initiated_by_user_id AND is_active)
        THEN RAISE EXCEPTION 'Başvuruyu başlatan kullanıcı bulunamadı veya aktif değil: %', p_initiated_by_user_id; END IF;
    IF p_initiated_by_user_id = v_sh.user_id THEN v_exit_type := c_exit_voluntary; ELSE
        IF NOT EXISTS (SELECT 1 FROM institution_shareholders WHERE institution_id = p_institution_id
        AND user_id = p_initiated_by_user_id AND is_active AND board_member) THEN RAISE EXCEPTION
            'Ortağın çıkarılması başvurusu sadece kurumun yönetim kurulu üyeleri tarafından açılabilir! user_id: %',
            p_initiated_by_user_id; END IF; v_exit_type := c_exit_forced; END IF; INSERT INTO approvals
        (requester_root_id, requester_role, approval_type, approval_threshold, request_data, expires_at) VALUES
        (p_initiated_by_user_id, c_role_user, c_apt_partner_exit, v_inst.board_approval_threshold, jsonb_build_object(
            'institution_id', p_institution_id, 'shareholder_id', p_shareholder_id, 'exit_type', v_exit_type ),
        CURRENT_TIMESTAMP + make_interval(days => p_valid_days)) RETURNING id INTO v_approval;
    IF v_exit_type = c_exit_voluntary THEN INSERT INTO approval_eligible_voters (approval_id, voter_id,
        voter_type, vote_weight) VALUES (v_approval, v_sh.user_id, 0, 1.0000); v_voters := 1; ELSE
        INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight)
        SELECT v_approval, user_id, 0, 1.0000 FROM institution_shareholders WHERE institution_id = p_institution_id
           AND is_active AND board_member AND id <> p_shareholder_id; GET DIAGNOSTICS v_voters = ROW_COUNT; END IF;
    UPDATE approvals SET total_weight = v_voters WHERE id = v_approval;
    INSERT INTO institution_partner_exit_details
        (approval_id, institution_id, shareholder_id, exit_type, redistribution_mode, reason, internal_approval_id) VALUES
        (v_approval, p_institution_id, p_shareholder_id, v_exit_type, p_redistribution_mode, p_reason, v_approval);
    IF v_exit_type = c_exit_voluntary THEN INSERT INTO approval_votes (approval_id, voter_id, voter_type,
        vote, comment) VALUES (v_approval, v_sh.user_id, 1, true, 'Gönüllü çıkış, otomatik onay oyu'); END IF;
    RETURN v_approval; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_provision_partner_exit_internal( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    c_apt_platform_approval CONSTANT SMALLINT := 16; c_role_user CONSTANT SMALLINT := 0;
    v_det institution_partner_exit_details%ROWTYPE; v_platform_inst_id INTEGER; v_external_approval UUID;
    v_voters INTEGER; BEGIN SELECT * INTO v_det FROM institution_partner_exit_details
    WHERE approval_id = p_approval_id FOR UPDATE; IF NOT FOUND OR NOT v_det.is_open THEN
        RAISE EXCEPTION 'Açık ortak çıkış başvurusu bulunamadı: %', p_approval_id; END IF;
    SELECT i.id INTO v_platform_inst_id FROM institutions i JOIN institution_licenses l ON l.institution_id = i.id
        WHERE l.license_type = 0 AND l.license_status = 0 AND i.is_active LIMIT 1;
    IF v_platform_inst_id IS NULL THEN RAISE EXCEPTION 'Platform kurumu yok'; END IF;
    INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold, request_data, expires_at)
    VALUES (v_det.requested_by_user_id, c_role_user, c_apt_platform_approval, 0.5000, jsonb_build_object(
        'institution_id', v_det.institution_id, 'shareholder_id', v_det.shareholder_id, 'exit_type', v_det.exit_type,
        'voter_institution_id', v_platform_inst_id, 'internal_approval_id', p_approval_id ),
        CURRENT_TIMESTAMP + INTERVAL '14 days') RETURNING id INTO v_external_approval;
    INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight)
    SELECT v_external_approval, s.user_id, 0, 1.0000 FROM institution_shareholders s
        WHERE s.institution_id = v_platform_inst_id AND s.is_active AND s.board_member
        AND NOT fn_is_user_affiliated_with_institution(s.user_id, v_det.institution_id);
    SELECT count(*) INTO v_voters FROM approval_eligible_voters WHERE approval_id = v_external_approval;
    UPDATE approvals SET total_weight = v_voters WHERE id = v_external_approval;
    UPDATE institution_partner_exit_details SET external_approval_id = v_external_approval
        WHERE approval_id = p_approval_id; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_provision_partner_exit_external( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    c_red_proportional CONSTANT SMALLINT := 1; c_settlement_draft CONSTANT SMALLINT := 0;
    c_exit_kind_partner CONSTANT SMALLINT := 1; v_det institution_partner_exit_details%ROWTYPE;
    v_inst institutions%ROWTYPE; v_sh institution_shareholders%ROWTYPE; v_initiator INTEGER; v_freed NUMERIC(9, 8);
    v_remaining NUMERIC(9, 8); v_n INTEGER; v_i INTEGER := 0; v_delta NUMERIC(9, 8); v_assigned NUMERIC(9, 8) := 0;
    r RECORD; BEGIN SELECT * INTO v_det FROM institution_partner_exit_details
    WHERE approval_id = p_approval_id FOR UPDATE; IF NOT FOUND OR NOT v_det.is_open THEN
        RAISE EXCEPTION 'Açık ortak çıkış başvurusu bulunamadı: %', p_approval_id; END IF;
    SELECT requester_root_id INTO v_initiator FROM approvals WHERE id = p_approval_id;
    SELECT * INTO v_inst FROM institutions WHERE id = v_det.institution_id FOR UPDATE;
    SELECT * INTO v_sh FROM institution_shareholders WHERE id = v_det.shareholder_id
        AND institution_id = v_det.institution_id AND is_active FOR UPDATE; IF NOT FOUND THEN
        RAISE EXCEPTION 'Çıkan ortak artık aktif değil! shareholder_id: %', v_det.shareholder_id; END IF;
    IF NOT EXISTS (SELECT 1 FROM institution_shareholders WHERE institution_id = v_det.institution_id
        AND is_active AND board_member AND id <> v_sh.id) THEN RAISE EXCEPTION
            'Çıkıştan sonra kurulda aktif üye kalmıyor, çıkış uygulanamaz! institution_id: %',
            v_det.institution_id; END IF; v_freed := v_sh.share_percentage;
    UPDATE institution_shareholders SET is_active = false, share_percentage = 0, board_member = false,
        exited_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP WHERE id = v_sh.id;
    IF v_det.redistribution_mode = c_red_proportional THEN SELECT COALESCE(SUM(share_percentage), 0), count(*)
        INTO v_remaining, v_n FROM institution_shareholders WHERE institution_id = v_det.institution_id AND is_active;
        IF v_remaining > 0 THEN FOR r IN SELECT id, share_percentage FROM institution_shareholders
            WHERE institution_id = v_det.institution_id AND is_active ORDER BY share_percentage, id LOOP
                v_i := v_i + 1; IF v_i = v_n THEN v_delta := v_freed - v_assigned; ELSE
                    v_delta := ROUND(v_freed * r.share_percentage / v_remaining, 8);
                    v_assigned := v_assigned + v_delta; END IF; UPDATE institution_shareholders
                    SET share_percentage = share_percentage + v_delta, updated_at = CURRENT_TIMESTAMP
                WHERE id = r.id; END LOOP; END IF; END IF;
    UPDATE worker_institution_positions SET is_active = false, ended_at = CURRENT_TIMESTAMP,
            termination_type = v_det.exit_type, terminated_by_user_id = v_initiator,
            termination_reason = v_det.reason, updated_at = CURRENT_TIMESTAMP WHERE user_id = v_sh.user_id
            AND institution_id = v_det.institution_id AND is_active;
    INSERT INTO institution_exit_settlements ( institution_id, user_id, exit_kind, governing_country_code, governing_region,
        shareholder_id, exit_approval_id, currency, share_percentage_at_exit, settlement_status ) VALUES (
        v_det.institution_id, v_sh.user_id, c_exit_kind_partner,
        v_inst.country_code, 0, v_sh.id, p_approval_id, v_inst.currency, v_freed, c_settlement_draft );
    UPDATE institution_partner_exit_details SET is_open = FALSE WHERE approval_id = p_approval_id; END; $$ LANGUAGE plpgsql;

COMMIT;