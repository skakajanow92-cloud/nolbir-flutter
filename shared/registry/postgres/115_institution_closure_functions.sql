-- ============================================================================
-- 115_institution_closure_functions.sql
-- Kurum kapanış ön koşulları, kapatma başvurusu, iç/dış onay provision,
-- kurum askıya alma ve askıdan çıkarma.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- KURUM KAPANIŞI ÖN KOŞULLARI
CREATE OR REPLACE FUNCTION fn_assert_institution_clear_for_closure(p_institution_id INTEGER) RETURNS VOID AS $$ DECLARE
    c_order_completed   CONSTANT SMALLINT := 4;  c_order_cancelled   CONSTANT SMALLINT := 5;
    c_settle_paid       CONSTANT SMALLINT := 4;
    c_dispute_closed    CONSTANT SMALLINT := 5;
    c_payroll_draft     CONSTANT SMALLINT := 0; c_payroll_approved  CONSTANT SMALLINT := 1;
    c_wd_open_a CONSTANT SMALLINT := 0;
    c_wd_open_b CONSTANT SMALLINT := 1; c_wd_open_c CONSTANT SMALLINT := 2; c_wd_open_d CONSTANT SMALLINT := 6;
    c_pol_first_pending CONSTANT SMALLINT := 0;
    c_pol_active        CONSTANT SMALLINT := 1;  c_pol_overdue       CONSTANT SMALLINT := 2;
    c_claim_rejected    CONSTANT SMALLINT := 4;
    c_claim_paid        CONSTANT SMALLINT := 5; c_dep_open_a CONSTANT SMALLINT := 0;
    c_dep_open_c CONSTANT SMALLINT := 2;  c_sub_active        CONSTANT SMALLINT := 0;
    c_sub_overdue       CONSTANT SMALLINT := 1; c_hold_active       CONSTANT SMALLINT := 0;
    c_escrow_open       CONSTANT SMALLINT := 0;
    c_partner_position_a CONSTANT SMALLINT := 2;
    c_partner_position_b CONSTANT SMALLINT := 3; v_hq_id UUID; v_n     INTEGER; v_msg   TEXT := ''; BEGIN
    IF NOT EXISTS (SELECT 1 FROM institutions WHERE id = p_institution_id) THEN
        RAISE EXCEPTION 'Kurum bulunamadı: %', p_institution_id; END IF;
    SELECT count(*) INTO v_n FROM institution_branches
    WHERE institution_id = p_institution_id AND is_active AND NOT is_headquarters;
    IF v_n > 0 THEN v_msg := v_msg || format('%s aktif şube (önce kapatılmalı); ', v_n); END IF;
    SELECT id INTO v_hq_id FROM institution_branches
    WHERE institution_id = p_institution_id AND is_headquarters AND is_active;
    IF v_hq_id IS NOT NULL THEN PERFORM set_config('nolbir.allow_hq_closure', '1', true);
        PERFORM fn_assert_branch_clear_for_closure(v_hq_id);
        PERFORM set_config('nolbir.allow_hq_closure', '', true); END IF;
    SELECT count(*) INTO v_n FROM marketplace_orders
    WHERE seller_institution_id = p_institution_id AND order_status NOT IN (c_order_completed, c_order_cancelled);
    IF v_n > 0 THEN v_msg := v_msg || format('%s tamamlanmamış sipariş; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM worker_institution_positions
    WHERE institution_id = p_institution_id AND is_active
      AND position_type NOT IN (c_partner_position_a, c_partner_position_b);
    IF v_n > 0 THEN v_msg := v_msg || format('%s aktif çalışan pozisyonu (önce sonlandırılıp hesaplaşılmalı); ', v_n); END IF;
    SELECT count(*) INTO v_n FROM institution_exit_settlements
    WHERE institution_id = p_institution_id AND settlement_status < c_settle_paid;
    IF v_n > 0 THEN v_msg := v_msg || format('%s sonuçlanmamış çıkış hesaplaşması; ', v_n); END IF;
    SELECT count(DISTINCT d.id) INTO v_n FROM disputes d JOIN dispute_parties p ON p.dispute_id = d.id
    WHERE p.institution_id = p_institution_id AND d.dispute_status < c_dispute_closed;
    IF v_n > 0 THEN v_msg := v_msg || format('%s açık uyuşmazlık; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM institution_government_tax_accounts
    WHERE institution_id = p_institution_id AND accrued_balance > 0;
    IF v_n > 0 THEN v_msg := v_msg || format('%s vergi hesabında ödenmemiş tahakkuk; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM payroll_runs
    WHERE institution_id = p_institution_id AND payroll_status IN (c_payroll_draft, c_payroll_approved);
    IF v_n > 0 THEN v_msg := v_msg || format('%s ödenmemiş bordro; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM withdrawal_requests WHERE assigned_institution_id = p_institution_id
      AND withdrawal_status IN (c_wd_open_a, c_wd_open_b, c_wd_open_c, c_wd_open_d);
    IF v_n > 0 THEN v_msg := v_msg || format('%s açık para çekme talebi (ajan kurum); ', v_n); END IF;
    SELECT count(*) INTO v_n FROM institution_deposit_requests
    WHERE institution_id = p_institution_id AND deposit_request_status BETWEEN c_dep_open_a AND c_dep_open_c;
    IF v_n > 0 THEN v_msg := v_msg || format('%s sonuçlanmamış mevduat talebi; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM insurance_policies WHERE issuing_institution_id = p_institution_id
      AND insurance_policy_status IN (c_pol_first_pending, c_pol_active, c_pol_overdue);
    IF v_n > 0 THEN v_msg := v_msg || format('%s yürürlükte sigorta poliçesi; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM insurance_claims
    WHERE institution_id = p_institution_id AND insurance_claim_status NOT IN (c_claim_rejected, c_claim_paid);
    IF v_n > 0 THEN v_msg := v_msg || format('%s sonuçlanmamış hasar dosyası; ', v_n); END IF;
    SELECT (SELECT count(*) FROM hosting_resource_subscriptions
            WHERE institution_id = p_institution_id AND hosting_resource_subscription_status IN (c_sub_active, c_sub_overdue))
         + (SELECT count(*) FROM saas_active_subscriptions s JOIN listings l ON l.id = s.listing_id
            WHERE l.institution_id = p_institution_id AND s.saas_active_subscription_status IN (c_sub_active, c_sub_overdue))
      INTO v_n; IF v_n > 0 THEN v_msg := v_msg || format('%s aktif abonelik (müşteriler için); ', v_n); END IF;
    SELECT count(*) INTO v_n FROM wallet_holds h JOIN wallets w ON w.id = h.wallet_id
    WHERE w.institution_id = p_institution_id AND h.wallet_hold_status = c_hold_active;
    IF v_n > 0 THEN v_msg := v_msg || format('%s aktif cüzdan blokajı; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM escrow_records e WHERE e.escrow_status = c_escrow_open
      AND (e.payer_wallet_id IN (SELECT id FROM wallets WHERE institution_id = p_institution_id)
           OR e.payee_wallet_id IN (SELECT id FROM wallets WHERE institution_id = p_institution_id));
    IF v_n > 0 THEN v_msg := v_msg || format('%s açık emanet (escrow) kaydı; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM fixed_assets WHERE owner_institution_id = p_institution_id AND is_active;
    IF v_n > 0 THEN v_msg := v_msg || format('%s aktif maddi varlık (satılmalı veya dağıtılmalı); ', v_n); END IF;
    SELECT (SELECT count(*) FROM institution_partner_application_details WHERE institution_id = p_institution_id AND is_open)
         + (SELECT count(*) FROM institution_partner_exit_details WHERE institution_id = p_institution_id AND is_open)
      INTO v_n; IF v_n > 0 THEN v_msg := v_msg || format('%s sonuçlanmamış ortaklık/çıkış başvurusu; ', v_n); END IF;
    IF v_msg <> '' THEN RAISE EXCEPTION 'Kurum kapatılamaz (institution_id: %): %',
        p_institution_id, rtrim(v_msg, '; '); END IF; END; $$ LANGUAGE plpgsql;

-- KAPATMA BAŞVURUSU
CREATE OR REPLACE FUNCTION fn_open_institution_closure( p_institution_id INTEGER, p_initiated_by_user_id INTEGER, p_reason TEXT,
    p_closure_path SMALLINT, p_platform_institution_id INTEGER DEFAULT NULL,
    p_valid_days INTEGER DEFAULT 30 ) RETURNS UUID AS $$ DECLARE c_apt_institution_closure CONSTANT SMALLINT := 3;
    c_apt_platform_approval CONSTANT SMALLINT := 17; c_role_user CONSTANT SMALLINT := 0; c_path_partners CONSTANT SMALLINT := 0;
    c_path_platform CONSTANT SMALLINT := 2; c_path_bankruptcy CONSTANT SMALLINT := 3; c_path_other_mandatory CONSTANT SMALLINT := 4;
    v_inst institutions%ROWTYPE; v_voter_inst INTEGER; v_threshold NUMERIC(5, 4); v_approval UUID;
    v_app_id UUID := gen_random_uuid(); v_voters INTEGER; v_platform_inst_id INTEGER; BEGIN
    IF COALESCE(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'Kapatma gerekçesi zorunludur!'; END IF;
    IF p_closure_path NOT IN (c_path_partners, c_path_platform, c_path_bankruptcy, c_path_other_mandatory) THEN RAISE EXCEPTION
        'Geçersiz kapatma yolu: % (0 ortak kararı, 2 platform zorunlu, 3 iflas, 4 diğer zorunlu)', p_closure_path; END IF;
    SELECT * INTO v_inst FROM institutions WHERE id = p_institution_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Kurum bulunamadı: %', p_institution_id; END IF;
    IF NOT v_inst.is_active THEN RAISE EXCEPTION 'Bu kurum zaten kapatılmış veya askıda.'; END IF;
    IF EXISTS (SELECT 1 FROM institution_closure_applications WHERE institution_id = p_institution_id
        AND institution_closure_application_status IN (0, 1)) THEN
        RAISE EXCEPTION 'Bu kurum için sonuçlanmamış bir kapatma başvurusu var!'; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_initiated_by_user_id AND is_active) THEN
        RAISE EXCEPTION 'Başvuruyu başlatan kullanıcı bulunamadı veya aktif değil: %', p_initiated_by_user_id; END IF;
    IF p_closure_path = c_path_partners THEN
        IF NOT EXISTS (SELECT 1 FROM institution_shareholders WHERE institution_id = p_institution_id
            AND user_id = p_initiated_by_user_id AND is_active AND board_member) THEN RAISE EXCEPTION
            'Kapatma başvurusu sadece kurumun aktif yönetim kurulu üyeleri tarafından açılabilir! user_id: %',
            p_initiated_by_user_id; END IF; v_voter_inst := p_institution_id; v_threshold := 1.0000;
        INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold, request_data, expires_at)
        VALUES (p_initiated_by_user_id, c_role_user, c_apt_institution_closure, v_threshold, jsonb_build_object(
            'institution_id', p_institution_id, 'closure_path', p_closure_path, 'voter_institution_id', v_voter_inst ),
            CURRENT_TIMESTAMP + make_interval(days => p_valid_days)) RETURNING id INTO v_approval;
        INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight) SELECT v_approval, user_id, 0, 1.0000
            FROM institution_shareholders WHERE institution_id = v_voter_inst AND is_active AND board_member;
        GET DIAGNOSTICS v_voters = ROW_COUNT; IF v_voters = 0 THEN
            RAISE EXCEPTION 'Oy kullanabilecek yönetim kurulu üyesi yok! institution_id: %', v_voter_inst; END IF;
        UPDATE approvals SET total_weight = v_voters WHERE id = v_approval;
        INSERT INTO institution_closure_applications
            (id, institution_id, approval_id, closure_path, initiated_by_user_id, reason, internal_approval_id)
        VALUES (v_app_id, p_institution_id, v_approval, p_closure_path, p_initiated_by_user_id, p_reason, v_approval);
        INSERT INTO approval_votes (approval_id, voter_id, voter_type, vote, comment)
        VALUES (v_approval, p_initiated_by_user_id, 1, true, 'Başvuruyu açan üyenin otomatik onay oyu'); ELSE
        IF p_platform_institution_id IS NULL OR p_platform_institution_id = p_institution_id THEN RAISE EXCEPTION
            'Zorunlu kapatma için kararı veren, kapatılan kurumdan farklı bir platform şirketi belirtilmelidir!'; END IF;
        SELECT board_approval_threshold INTO v_threshold FROM institutions WHERE id = p_platform_institution_id AND is_active;
        IF NOT FOUND THEN RAISE EXCEPTION 'Platform şirketi bulunamadı veya aktif değil: %', p_platform_institution_id; END IF;
        IF NOT EXISTS (SELECT 1 FROM institution_shareholders WHERE institution_id = p_platform_institution_id
            AND user_id = p_initiated_by_user_id AND is_active AND board_member)
            OR fn_is_user_affiliated_with_institution(p_initiated_by_user_id, p_institution_id) THEN RAISE EXCEPTION
            'Zorunlu kapatmayı yalnızca platform şirketinin kurul üyeleri, kapatılan kuruma bağlı olmamak şartıyla başlatabilir! user_id: %',
            p_initiated_by_user_id; END IF; v_voter_inst := p_platform_institution_id;
        INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold, request_data, expires_at)
        VALUES (p_initiated_by_user_id, c_role_user, c_apt_platform_approval, v_threshold, jsonb_build_object(
            'institution_id', p_institution_id, 'closure_path', p_closure_path, 'voter_institution_id', v_voter_inst ),
            CURRENT_TIMESTAMP + make_interval(days => p_valid_days)) RETURNING id INTO v_approval;
        INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight)
        SELECT v_approval, user_id, 0, 1.0000 FROM institution_shareholders WHERE institution_id = v_voter_inst
        AND is_active AND board_member AND NOT fn_is_user_affiliated_with_institution(user_id, p_institution_id);
        GET DIAGNOSTICS v_voters = ROW_COUNT; IF v_voters = 0 THEN
            RAISE EXCEPTION 'Oy kullanabilecek yönetim kurulu üyesi yok! institution_id: %', v_voter_inst; END IF;
        UPDATE approvals SET total_weight = v_voters WHERE id = v_approval;
        INSERT INTO institution_closure_applications (id, institution_id, approval_id, closure_path, initiated_by_user_id,
            reason, external_approval_id) VALUES
            (v_app_id, p_institution_id, v_approval, p_closure_path, p_initiated_by_user_id, p_reason, v_approval);
        INSERT INTO approval_votes (approval_id, voter_id, voter_type, vote, comment)
        VALUES (v_approval, p_initiated_by_user_id, 1, true, 'Başvuruyu açan üyenin otomatik onay oyu');
    END IF; RETURN v_app_id; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_provision_institution_closure_internal( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    c_apt_platform_approval CONSTANT SMALLINT := 17; c_role_user CONSTANT SMALLINT := 0;
    v_app institution_closure_applications%ROWTYPE; v_platform_inst_id INTEGER; v_external_approval UUID;
    v_voters INTEGER; BEGIN SELECT * INTO v_app FROM institution_closure_applications WHERE approval_id = p_approval_id
    FOR UPDATE; IF NOT FOUND THEN RAISE EXCEPTION 'Kapatma başvurusu bulunamadı: %', p_approval_id; END IF;
    SELECT i.id INTO v_platform_inst_id FROM institutions i JOIN institution_licenses l ON l.institution_id = i.id
        WHERE l.license_type = 0 AND l.license_status = 0 AND i.is_active LIMIT 1; IF v_platform_inst_id IS NULL THEN
        RAISE EXCEPTION 'Platform kurumu yok'; END IF;
    INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold, request_data, expires_at)
    VALUES (v_app.initiated_by_user_id, c_role_user, c_apt_platform_approval, 0.5000, jsonb_build_object(
        'institution_id', v_app.institution_id, 'closure_path', v_app.closure_path, 'voter_institution_id', v_platform_inst_id,
        'internal_approval_id', p_approval_id, 'closure_application_id', v_app.id ), CURRENT_TIMESTAMP + INTERVAL '14 days')
    RETURNING id INTO v_external_approval; INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight)
    SELECT v_external_approval, s.user_id, 0, 1.0000 FROM institution_shareholders s
        WHERE s.institution_id = v_platform_inst_id AND s.is_active AND s.board_member
        AND NOT fn_is_user_affiliated_with_institution(s.user_id, v_app.institution_id);
    SELECT count(*) INTO v_voters FROM approval_eligible_voters WHERE approval_id = v_external_approval;
    UPDATE approvals SET total_weight = v_voters WHERE id = v_external_approval;
    UPDATE institution_closure_applications SET external_approval_id = v_external_approval
        WHERE approval_id = p_approval_id; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_provision_institution_closure_external( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    c_closure_in_progress CONSTANT SMALLINT := 1; BEGIN UPDATE institution_closure_applications
        SET institution_closure_application_status = c_closure_in_progress, approved_at = CURRENT_TIMESTAMP,
        updated_at = CURRENT_TIMESTAMP WHERE approval_id = p_approval_id
        AND institution_closure_application_status = 0; END; $$ LANGUAGE plpgsql;

-- KURUM ASKIYA ALMA
CREATE OR REPLACE FUNCTION fn_open_institution_suspension( p_institution_id INTEGER, p_initiated_by_user_id INTEGER, p_reason TEXT,
    p_effective_until TIMESTAMP WITH TIME ZONE DEFAULT NULL,
    p_platform_institution_id INTEGER DEFAULT NULL, p_valid_days INTEGER DEFAULT 14 ) RETURNS UUID AS $$ DECLARE
    c_apt_suspension CONSTANT SMALLINT := 18; c_role_user CONSTANT SMALLINT := 0; v_inst institutions%ROWTYPE;
    v_platform_inst_id INTEGER; v_approval UUID; v_voters INTEGER; BEGIN
    IF COALESCE(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'Askıya alma gerekçesi zorunludur!'; END IF;
    SELECT * INTO v_inst FROM institutions WHERE id = p_institution_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Kurum bulunamadı: %', p_institution_id; END IF;
    IF v_inst.compliance_status <> 0 THEN RAISE EXCEPTION 'Kurum zaten askıda veya kapalı (durum: %)', v_inst.compliance_status; END IF;
    IF NOT v_inst.is_active THEN RAISE EXCEPTION 'Kurum aktif değil (kapatılmış veya askıda)'; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_initiated_by_user_id AND is_active) THEN
        RAISE EXCEPTION 'İşlemi başlatan kullanıcı bulunamadı veya aktif değil: %', p_initiated_by_user_id; END IF;
    IF p_platform_institution_id IS NOT NULL THEN v_platform_inst_id := p_platform_institution_id; ELSE
        SELECT i.id INTO v_platform_inst_id FROM institutions i JOIN institution_licenses l ON l.institution_id = i.id
         WHERE l.license_type = 0 AND l.license_status = 0 AND i.is_active LIMIT 1;
        IF v_platform_inst_id IS NULL THEN RAISE EXCEPTION 'Platform kurumu yok'; END IF; END IF;
    IF NOT EXISTS ( SELECT 1 FROM institution_shareholders WHERE institution_id = v_platform_inst_id
        AND user_id = p_initiated_by_user_id AND is_active AND board_member ) THEN
        RAISE EXCEPTION 'Askıya alma yalnızca platform kuruluşunun aktif kurul üyeleri tarafından başlatılabilir! user_id: %',
        p_initiated_by_user_id; END IF;
    IF EXISTS ( SELECT 1 FROM approvals WHERE approval_type = c_apt_suspension AND approval_status = 0
        AND (request_data->>'institution_id')::int = p_institution_id ) THEN
        RAISE EXCEPTION 'Bu kurum için bekleyen bir askıya alma başvurusu var!'; END IF;
    INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold,
        request_data, expires_at) VALUES (p_initiated_by_user_id, c_role_user, c_apt_suspension, 0.5000,
        jsonb_build_object( 'institution_id', p_institution_id, 'reason', p_reason, 'effective_until', p_effective_until,
            'voter_institution_id', v_platform_inst_id ),
        CURRENT_TIMESTAMP + make_interval(days => p_valid_days)) RETURNING id INTO v_approval;
    INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight)
    SELECT v_approval, s.user_id, 0, 1.0000 FROM institution_shareholders s WHERE s.institution_id = v_platform_inst_id
        AND s.is_active AND s.board_member AND NOT fn_is_user_affiliated_with_institution(s.user_id, p_institution_id);
    SELECT count(*) INTO v_voters FROM approval_eligible_voters WHERE approval_id = v_approval;
    IF v_voters = 0 THEN RAISE EXCEPTION 'Oy kullanabilecek platform kurul üyesi yok (hedef kuruma bağlı olmayan)'; END IF;
    UPDATE approvals SET total_weight = v_voters WHERE id = v_approval;
    UPDATE institutions SET suspension_approval_id = v_approval WHERE id = p_institution_id;
    INSERT INTO approval_votes (approval_id, voter_id, voter_type, vote, comment) VALUES
        (v_approval, p_initiated_by_user_id, 1, true, 'Askıya alma başvurusu, otomatik onay oyu');
    RETURN v_approval; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_provision_institution_suspension( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    c_action_suspend CONSTANT SMALLINT := 0; v_inst_id INTEGER; v_reason TEXT; v_effective_until TIMESTAMP WITH TIME ZONE;
    v_inst institutions%ROWTYPE; v_reviewer INTEGER; v_old_status SMALLINT; BEGIN
    SELECT (request_data->>'institution_id')::int, request_data->>'reason',
        (request_data->>'effective_until')::timestamptz INTO v_inst_id, v_reason, v_effective_until
        FROM approvals WHERE id = p_approval_id;
    SELECT * INTO v_inst FROM institutions WHERE id = v_inst_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Kurum bulunamadı: %', v_inst_id; END IF;
    IF v_inst.compliance_status <> 0 THEN RAISE EXCEPTION 'Kurum zaten askıda veya kapalı (durum: %)', v_inst.compliance_status; END IF;
    SELECT voter_id INTO v_reviewer FROM approval_votes WHERE approval_id = p_approval_id AND vote = true ORDER BY voted_at LIMIT 1;
    IF v_reviewer IS NULL THEN v_reviewer := (SELECT requester_root_id FROM approvals WHERE id = p_approval_id); END IF;
    v_old_status := v_inst.compliance_status;
    UPDATE institutions SET compliance_status = 1, is_active = false, suspension_reason = v_reason,
        suspended_at = CURRENT_TIMESTAMP, suspended_by_user_id = v_reviewer, updated_at = CURRENT_TIMESTAMP
        WHERE id = v_inst_id;
    INSERT INTO institution_suspension_log (institution_id, approval_id, action_type, previous_status, new_status,
        reason, effective_until, performed_by_user_id) VALUES (v_inst_id, p_approval_id, c_action_suspend,
        v_old_status, 1, v_reason, v_effective_until, v_reviewer); END; $$ LANGUAGE plpgsql;

-- KURUM ASKIDAN ÇIKARMA
CREATE OR REPLACE FUNCTION fn_open_institution_reactivation( p_institution_id INTEGER, p_initiated_by_user_id INTEGER,
    p_reason TEXT, p_platform_institution_id INTEGER DEFAULT NULL, p_valid_days INTEGER DEFAULT 14) RETURNS UUID AS $$ DECLARE
    c_apt_reactivation CONSTANT SMALLINT := 19; c_role_user CONSTANT SMALLINT := 0; v_inst institutions%ROWTYPE;
    v_platform_inst_id INTEGER; v_approval UUID; v_voters INTEGER; BEGIN
    IF COALESCE(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'Askıdan çıkarma gerekçesi zorunludur!'; END IF;
    SELECT * INTO v_inst FROM institutions WHERE id = p_institution_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Kurum bulunamadı: %', p_institution_id; END IF;
    IF v_inst.compliance_status <> 1 THEN RAISE EXCEPTION 'Kurum askıda değil (durum: %)', v_inst.compliance_status; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_initiated_by_user_id AND is_active) THEN
        RAISE EXCEPTION 'İşlemi başlatan kullanıcı bulunamadı veya aktif değil: %', p_initiated_by_user_id; END IF;
    IF p_platform_institution_id IS NOT NULL THEN v_platform_inst_id := p_platform_institution_id; ELSE
        SELECT i.id INTO v_platform_inst_id FROM institutions i JOIN institution_licenses l ON l.institution_id = i.id
        WHERE l.license_type = 0 AND l.license_status = 0 AND i.is_active LIMIT 1;
        IF v_platform_inst_id IS NULL THEN RAISE EXCEPTION 'Platform kurumu yok'; END IF; END IF;
    IF NOT EXISTS ( SELECT 1 FROM institution_shareholders WHERE institution_id = v_platform_inst_id
        AND user_id = p_initiated_by_user_id AND is_active AND board_member ) THEN RAISE EXCEPTION
        'Askıdan çıkarma yalnızca platform kuruluşunun aktif kurul üyeleri tarafından başlatılabilir! user_id: %',
        p_initiated_by_user_id; END IF; IF EXISTS ( SELECT 1 FROM approvals WHERE approval_type = c_apt_reactivation
        AND approval_status = 0 AND (request_data->>'institution_id')::int = p_institution_id ) THEN
        RAISE EXCEPTION 'Bu kurum için bekleyen bir askıdan çıkarma başvurusu var!'; END IF;
    INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold, request_data, expires_at)
    VALUES (p_initiated_by_user_id, c_role_user, c_apt_reactivation, 0.5000, jsonb_build_object( 'institution_id',
        p_institution_id, 'reason', p_reason, 'voter_institution_id', v_platform_inst_id ),
        CURRENT_TIMESTAMP + make_interval(days => p_valid_days)) RETURNING id INTO v_approval;
    INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight)
    SELECT v_approval, s.user_id, 0, 1.0000 FROM institution_shareholders s WHERE s.institution_id = v_platform_inst_id
        AND s.is_active AND s.board_member AND NOT fn_is_user_affiliated_with_institution(s.user_id, p_institution_id);
    SELECT count(*) INTO v_voters FROM approval_eligible_voters WHERE approval_id = v_approval;
    IF v_voters = 0 THEN RAISE EXCEPTION 'Oy kullanabilecek platform kurul üyesi yok'; END IF;
    UPDATE approvals SET total_weight = v_voters WHERE id = v_approval;
    UPDATE institutions SET reactivation_approval_id = v_approval WHERE id = p_institution_id;
    INSERT INTO approval_votes (approval_id, voter_id, voter_type, vote, comment)
    VALUES (v_approval, p_initiated_by_user_id, 1, true, 'Askıdan çıkarma başvurusu, otomatik onay oyu');
    RETURN v_approval; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_provision_institution_reactivation( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    c_action_reactivate CONSTANT SMALLINT := 1; v_inst_id INTEGER; v_reason TEXT;
    v_inst institutions%ROWTYPE; v_reviewer INTEGER; v_old_status SMALLINT; BEGIN
    SELECT (request_data->>'institution_id')::int, request_data->>'reason' INTO v_inst_id, v_reason
        FROM approvals WHERE id = p_approval_id;
    SELECT * INTO v_inst FROM institutions WHERE id = v_inst_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Kurum bulunamadı: %', v_inst_id; END IF;
    IF v_inst.compliance_status <> 1 THEN RAISE EXCEPTION 'Kurum askıda değil (durum: %)', v_inst.compliance_status; END IF;
    SELECT voter_id INTO v_reviewer FROM approval_votes WHERE approval_id = p_approval_id AND vote = true ORDER BY voted_at LIMIT 1;
    IF v_reviewer IS NULL THEN v_reviewer := (SELECT requester_root_id FROM approvals WHERE id = p_approval_id); END IF;
    v_old_status := v_inst.compliance_status;
    UPDATE institutions SET compliance_status = 0, is_active = true, suspension_reason = NULL,
        suspended_at = NULL, suspended_by_user_id = NULL, updated_at = CURRENT_TIMESTAMP WHERE id = v_inst_id;
    INSERT INTO institution_suspension_log (institution_id, approval_id, action_type, previous_status, new_status,
        reason, performed_by_user_id) VALUES (v_inst_id, p_approval_id, c_action_reactivate,
        v_old_status, 0, v_reason, v_reviewer); END; $$ LANGUAGE plpgsql;

COMMIT;