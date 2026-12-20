-- ============================================================================
-- 114_branch_closure_functions.sql
-- Şube kapatma ön koşulları, kapatma başvurusu, iç/dış onay provision,
-- şube askıya alma ve askıdan çıkarma.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- KAPANIŞ ÖN KOŞULU: engelleyen her şeyi tek mesajda listeler
CREATE OR REPLACE FUNCTION fn_assert_branch_clear_for_closure(p_branch_id UUID) RETURNS VOID AS $$ DECLARE
    c_pos_open CONSTANT SMALLINT := 0;
    c_order_completed  CONSTANT SMALLINT := 4;
    c_order_cancelled  CONSTANT SMALLINT := 5; c_run_in_progress  CONSTANT SMALLINT := 1;
    c_run_planned  CONSTANT SMALLINT := 0;
    c_ship_delivered   CONSTANT SMALLINT := 4;
    c_ship_failed      CONSTANT SMALLINT := 5; c_payroll_approved CONSTANT SMALLINT := 1;
    c_payroll_draft    CONSTANT SMALLINT := 0;
    v_hq  BOOLEAN; v_n   INTEGER; v_msg TEXT := ''; BEGIN
    SELECT is_headquarters INTO v_hq FROM institution_branches WHERE id = p_branch_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Şube bulunamadı: %', p_branch_id; END IF; IF v_hq THEN RAISE EXCEPTION
        'Merkez şube kapatılamaz! Önce başka bir şube merkez yapılmalı veya kurum kapatma süreci kullanılmalı. branch_id: %',
        p_branch_id; END IF; SELECT count(*) INTO v_n FROM pos_sessions WHERE branch_id = p_branch_id
    AND pos_session_status = c_pos_open; IF v_n > 0 THEN v_msg := v_msg || format('%s açık POS oturumu; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM listing_branch_stock WHERE branch_id = p_branch_id AND
    (stock_quantity > 0 OR reserved_quantity > 0);
    IF v_n > 0 THEN v_msg := v_msg || format('%s ürün/parti kaleminde stok veya rezerve stok; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM raw_material_branch_stock
    WHERE branch_id = p_branch_id AND (stock_quantity > 0 OR reserved_quantity > 0);
    IF v_n > 0 THEN v_msg := v_msg || format('%s hammadde kaleminde stok veya rezerve stok; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM booking_availability_slots
    WHERE branch_id = p_branch_id AND booked_capacity > 0 AND slot_end > CURRENT_TIMESTAMP;
    IF v_n > 0 THEN v_msg := v_msg || format('%s rezervasyon slotunda aktif rezervasyon; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM marketplace_orders WHERE branch_id = p_branch_id AND order_status
    NOT IN (c_order_completed, c_order_cancelled); IF v_n > 0 THEN v_msg := v_msg || format('%s tamamlanmamış sipariş; ', v_n);
    END IF; SELECT count(*) INTO v_n FROM production_runs WHERE branch_id = p_branch_id AND production_run_status
    IN (c_run_planned, c_run_in_progress); IF v_n > 0 THEN v_msg := v_msg || format('%s açık üretim partisi; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM logistics_shipment_details WHERE origin_branch_id = p_branch_id
    AND logistics_shipment_detail_status NOT IN (c_ship_delivered, c_ship_failed);
    IF v_n > 0 THEN v_msg := v_msg || format('%s teslim edilmemiş gönderi; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM payroll_runs WHERE branch_id = p_branch_id AND payroll_status
    IN (c_payroll_draft, c_payroll_approved); IF v_n > 0 THEN v_msg := v_msg || format('%s ödenmemiş bordro; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM worker_institution_positions WHERE branch_id = p_branch_id AND is_active;
    IF v_n > 0 THEN v_msg := v_msg || format('%s şubede çalışan aktif pozisyon; ', v_n); END IF;
    IF v_msg <> '' THEN RAISE EXCEPTION 'Şube kapatılamaz (branch_id: %): %', p_branch_id, rtrim(v_msg, '; ');
    END IF; END; $$ LANGUAGE plpgsql STABLE;

-- KAPATMA BAŞVURUSU: oy birliği (eşik 1.0000)
CREATE OR REPLACE FUNCTION fn_open_branch_closure( p_institution_id INTEGER, p_branch_id UUID,
    p_initiated_by_user_id INTEGER, p_reason TEXT, p_closure_path SMALLINT DEFAULT 0,
    p_platform_institution_id INTEGER DEFAULT NULL,
    p_valid_days INTEGER DEFAULT 30 ) RETURNS UUID AS $$ DECLARE c_apt_branch_closure CONSTANT SMALLINT := 2;
    c_apt_platform_approval CONSTANT SMALLINT := 23; c_role_user CONSTANT SMALLINT := 0; c_path_partners CONSTANT SMALLINT := 0;
    c_path_platform CONSTANT SMALLINT := 2; v_branch institution_branches%ROWTYPE; v_platform_inst_id INTEGER;
    v_threshold NUMERIC(5,4); v_approval UUID; v_voters INTEGER; BEGIN IF COALESCE(btrim(p_reason), '') = '' THEN
        RAISE EXCEPTION 'Kapatma gerekçesi zorunludur!'; END IF; IF p_closure_path NOT IN (c_path_partners, c_path_platform) THEN
        RAISE EXCEPTION 'Geçersiz kapatma yolu: % (0=kurul, 2=platform)', p_closure_path; END IF;
    SELECT * INTO v_branch FROM institution_branches WHERE id = p_branch_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Şube bulunamadı: %', p_branch_id; END IF;
    IF NOT v_branch.is_active THEN RAISE EXCEPTION 'Bu şube zaten kapatılmış.'; END IF;
    IF v_branch.is_headquarters THEN RAISE EXCEPTION 'Merkez şube için kapatma başvurusu açılamaz! branch_id: %', p_branch_id; END IF;
    IF EXISTS (SELECT 1 FROM institution_branch_closure_details
        WHERE branch_id = p_branch_id AND is_open) THEN RAISE EXCEPTION 'Bu şube için sonuçlanmamış bir kapatma başvurusu var!'; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_initiated_by_user_id AND is_active) THEN
        RAISE EXCEPTION 'Başvuruyu başlatan kullanıcı bulunamadı veya aktif değil: %', p_initiated_by_user_id; END IF;
    SELECT * INTO v_branch FROM institution_branches WHERE id = p_branch_id AND institution_id = p_institution_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Şube bulunamadı veya bu kuruma ait değil! branch_id: %, institution_id: %',
        p_branch_id, p_institution_id; END IF; IF p_closure_path = c_path_partners THEN
        IF NOT EXISTS (SELECT 1 FROM institution_shareholders WHERE institution_id = v_branch.institution_id
            AND user_id = p_initiated_by_user_id AND is_active AND board_member) THEN RAISE EXCEPTION
            'Şube kapatma başvurusu sadece kurumun aktif yönetim kurulu üyeleri tarafından açılabilir! user_id: %',
            p_initiated_by_user_id; END IF;
        INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold, request_data, expires_at)
        VALUES (p_initiated_by_user_id, c_role_user, c_apt_branch_closure, 1.0000, jsonb_build_object(
            'institution_id', v_branch.institution_id, 'branch_id', p_branch_id, 'closure_path', p_closure_path),
            CURRENT_TIMESTAMP + make_interval(days => p_valid_days)) RETURNING id INTO v_approval;
        INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight)
        SELECT v_approval, user_id, 0, 1.0000 FROM institution_shareholders WHERE institution_id = v_branch.institution_id
            AND is_active AND board_member; GET DIAGNOSTICS v_voters = ROW_COUNT; IF v_voters = 0 THEN
            RAISE EXCEPTION 'Oy kullanabilecek yönetim kurulu üyesi yok! institution_id: %', v_branch.institution_id; END IF;
        UPDATE approvals SET total_weight = v_voters WHERE id = v_approval;
        INSERT INTO institution_branch_closure_details (approval_id, institution_id, branch_id, reason, closure_path,
            internal_approval_id) VALUES (v_approval, v_branch.institution_id, p_branch_id, p_reason, p_closure_path, v_approval);
        INSERT INTO approval_votes (approval_id, voter_id, voter_type, vote, comment) VALUES
            (v_approval, p_initiated_by_user_id, 1, true, 'Başvuruyu açan üyenin otomatik onay oyu'); ELSE
        IF p_platform_institution_id IS NULL OR p_platform_institution_id = v_branch.institution_id THEN RAISE EXCEPTION
            'Zorunlu kapatma için kararı veren, kapatılan kurumdan farklı bir platform şirketi belirtilmelidir!'; END IF;
        SELECT board_approval_threshold INTO v_threshold FROM institutions WHERE id = p_platform_institution_id AND is_active;
        IF NOT FOUND THEN RAISE EXCEPTION 'Platform şirketi bulunamadı veya aktif değil: %', p_platform_institution_id; END IF;
        IF NOT EXISTS (SELECT 1 FROM institution_shareholders WHERE institution_id = p_platform_institution_id
            AND user_id = p_initiated_by_user_id AND is_active AND board_member)
            OR fn_is_user_affiliated_with_institution(p_initiated_by_user_id, v_branch.institution_id) THEN RAISE EXCEPTION
            'Zorunlu kapatmayı yalnızca platform şirketinin kurul üyeleri, kapatılan kuruma bağlı olmamak şartıyla başlatabilir! user_id: %',
            p_initiated_by_user_id; END IF; INSERT INTO approvals (requester_root_id, requester_role, approval_type,
            approval_threshold, request_data, expires_at) VALUES (p_initiated_by_user_id, c_role_user, c_apt_platform_approval,
            v_threshold, jsonb_build_object( 'institution_id', v_branch.institution_id, 'branch_id', p_branch_id,
            'closure_path', p_closure_path, 'voter_institution_id', p_platform_institution_id ),
            CURRENT_TIMESTAMP + make_interval(days => p_valid_days)) RETURNING id INTO v_approval;
        INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight) SELECT v_approval, user_id, 0, 1.0000
            FROM institution_shareholders WHERE institution_id = p_platform_institution_id AND is_active AND board_member
            AND NOT fn_is_user_affiliated_with_institution(user_id, v_branch.institution_id); GET DIAGNOSTICS v_voters = ROW_COUNT;
        IF v_voters = 0 THEN RAISE EXCEPTION 'Oy kullanabilecek platform kurul üyesi yok'; END IF;
        UPDATE approvals SET total_weight = v_voters WHERE id = v_approval;
        INSERT INTO institution_branch_closure_details (approval_id, institution_id, branch_id, reason, closure_path,
        external_approval_id) VALUES (v_approval, v_branch.institution_id, p_branch_id, p_reason, p_closure_path, v_approval);
        INSERT INTO approval_votes (approval_id, voter_id, voter_type, vote, comment) VALUES (v_approval, p_initiated_by_user_id,
            1, true, 'Başvuruyu açan üyenin otomatik onay oyu'); END IF; RETURN v_approval; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_provision_branch_closure_internal( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    c_apt_platform_approval CONSTANT SMALLINT := 23; c_role_user CONSTANT SMALLINT := 0;
    v_det institution_branch_closure_details%ROWTYPE; v_platform_inst_id INTEGER; v_external_approval UUID;
    v_voters INTEGER; BEGIN SELECT * INTO v_det FROM institution_branch_closure_details
    WHERE approval_id = p_approval_id FOR UPDATE; IF NOT FOUND OR NOT v_det.is_open THEN
        RAISE EXCEPTION 'Açık şube kapatma başvurusu bulunamadı: %', p_approval_id; END IF;
    SELECT i.id INTO v_platform_inst_id FROM institutions i JOIN institution_licenses l ON l.institution_id = i.id
        WHERE l.license_type = 0 AND l.license_status = 0 AND i.is_active LIMIT 1;
    IF v_platform_inst_id IS NULL THEN RAISE EXCEPTION 'Platform kurumu yok'; END IF;
    INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold, request_data, expires_at)
    VALUES (v_det.requested_by_user_id, c_role_user, c_apt_platform_approval, 0.5000, jsonb_build_object(
        'institution_id', v_det.institution_id, 'branch_id', v_det.branch_id, 'closure_path', v_det.closure_path,
        'voter_institution_id', v_platform_inst_id, 'internal_approval_id', p_approval_id ),
        CURRENT_TIMESTAMP + INTERVAL '14 days') RETURNING id INTO v_external_approval;
    INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight)
    SELECT v_external_approval, s.user_id, 0, 1.0000 FROM institution_shareholders s WHERE s.institution_id = v_platform_inst_id
        AND s.is_active AND s.board_member AND NOT fn_is_user_affiliated_with_institution(s.user_id, v_det.institution_id);
    SELECT count(*) INTO v_voters FROM approval_eligible_voters WHERE approval_id = v_external_approval;
    UPDATE approvals SET total_weight = v_voters WHERE id = v_external_approval;
    UPDATE institution_branch_closure_details SET external_approval_id = v_external_approval
        WHERE approval_id = p_approval_id; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_provision_branch_closure_external( p_approval_id UUID ) RETURNS VOID AS $$ BEGIN
    UPDATE institution_branch_closure_details SET approved_at = CURRENT_TIMESTAMP
        WHERE approval_id = p_approval_id; END; $$ LANGUAGE plpgsql;

-- ŞUBE ASKIYA ALMA
CREATE OR REPLACE FUNCTION fn_open_branch_suspension( p_institution_id INTEGER, p_branch_id UUID, p_initiated_by_user_id INTEGER,
    p_reason TEXT, p_platform_institution_id INTEGER DEFAULT NULL, p_valid_days INTEGER DEFAULT 14 ) RETURNS UUID AS $$ DECLARE
    c_apt_branch_suspension CONSTANT SMALLINT := 24; c_role_user CONSTANT SMALLINT := 0; v_branch institution_branches%ROWTYPE;
    v_platform_inst_id INTEGER; v_threshold NUMERIC(5,4); v_approval UUID; v_voters INTEGER; BEGIN
    IF COALESCE(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'Askıya alma gerekçesi zorunludur!'; END IF;
    SELECT * INTO v_branch FROM institution_branches WHERE id = p_branch_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Şube bulunamadı: %', p_branch_id; END IF;
    IF NOT v_branch.is_active THEN RAISE EXCEPTION 'Şube aktif değil'; END IF;
    IF v_branch.suspension_approval_id IS NOT NULL THEN RAISE EXCEPTION 'Bu şube için bekleyen askıya alma başvurusu var!'; END IF;
    IF p_platform_institution_id IS NOT NULL THEN v_platform_inst_id := p_platform_institution_id; ELSE
        SELECT i.id INTO v_platform_inst_id FROM institutions i JOIN institution_licenses l ON l.institution_id = i.id
        WHERE l.license_type = 0 AND l.license_status = 0 AND i.is_active LIMIT 1;
        IF v_platform_inst_id IS NULL THEN RAISE EXCEPTION 'Platform kurumu yok'; END IF; END IF;
    IF NOT EXISTS ( SELECT 1 FROM institution_shareholders WHERE institution_id = v_platform_inst_id
            AND user_id = p_initiated_by_user_id AND is_active AND board_member ) THEN RAISE EXCEPTION
            'Şube askıya alma yalnızca platform kuruluşunun aktif kurul üyeleri tarafından başlatılabilir! user_id: %',
            p_initiated_by_user_id; END IF; SELECT board_approval_threshold INTO v_threshold
            FROM institutions WHERE id = v_platform_inst_id; SELECT * INTO v_branch FROM institution_branches
            WHERE id = p_branch_id AND institution_id = p_institution_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Şube bulunamadı veya bu kuruma ait değil! branch_id: %, institution_id: %',
        p_branch_id, p_institution_id; END IF;
    INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold, request_data, expires_at)
    VALUES (p_initiated_by_user_id, c_role_user, c_apt_branch_suspension, v_threshold, jsonb_build_object(
        'branch_id', p_branch_id, 'institution_id', v_branch.institution_id, 'reason', p_reason, 'voter_institution_id',
        v_platform_inst_id ), CURRENT_TIMESTAMP + make_interval(days => p_valid_days)) RETURNING id INTO v_approval;
    INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight)
    SELECT v_approval, s.user_id, 0, 1.0000 FROM institution_shareholders s WHERE s.institution_id = v_platform_inst_id
        AND s.is_active AND s.board_member AND NOT fn_is_user_affiliated_with_institution(s.user_id, v_branch.institution_id);
    SELECT count(*) INTO v_voters FROM approval_eligible_voters WHERE approval_id = v_approval;
    IF v_voters = 0 THEN RAISE EXCEPTION 'Oy kullanabilecek platform kurul üyesi yok'; END IF;
    UPDATE approvals SET total_weight = v_voters WHERE id = v_approval;
    UPDATE institution_branches SET suspension_approval_id = v_approval WHERE id = p_branch_id;
    INSERT INTO approval_votes (approval_id, voter_id, voter_type, vote, comment)
    VALUES (v_approval, p_initiated_by_user_id, 1, true, 'Şube askıya alma, otomatik onay oyu');
    RETURN v_approval; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_provision_branch_suspension( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    c_action_suspend CONSTANT SMALLINT := 0; v_branch_id UUID; v_institution_id INTEGER; v_reason TEXT;
    v_branch institution_branches%ROWTYPE; v_reviewer INTEGER; BEGIN SELECT (request_data->>'branch_id')::uuid,
        (request_data->>'institution_id')::int, request_data->>'reason' INTO v_branch_id, v_institution_id, v_reason
        FROM approvals WHERE id = p_approval_id; SELECT * INTO v_branch FROM institution_branches
    WHERE id = v_branch_id FOR UPDATE; IF NOT FOUND THEN RAISE EXCEPTION 'Şube bulunamadı: %', v_branch_id; END IF;
    IF NOT v_branch.is_active THEN RAISE EXCEPTION 'Şube zaten pasif'; END IF; SELECT voter_id INTO v_reviewer
        FROM approval_votes WHERE approval_id = p_approval_id AND vote = true ORDER BY voted_at LIMIT 1;
    IF v_reviewer IS NULL THEN v_reviewer := (SELECT requester_root_id FROM approvals WHERE id = p_approval_id); END IF;
    UPDATE institution_branches SET is_active = false, suspension_reason = v_reason, suspended_at = CURRENT_TIMESTAMP,
        suspended_by_user_id = v_reviewer, updated_at = CURRENT_TIMESTAMP WHERE id = v_branch_id;
    INSERT INTO branch_suspension_log (branch_id, institution_id, approval_id, action_type,
        previous_status, new_status, reason, performed_by_user_id) VALUES (v_branch_id,
        v_institution_id, p_approval_id, c_action_suspend, true, false, v_reason, v_reviewer); END; $$ LANGUAGE plpgsql;

-- ŞUBE ASKIDAN ÇIKARMA
CREATE OR REPLACE FUNCTION fn_open_branch_reactivation( p_institution_id INTEGER, p_branch_id UUID, p_initiated_by_user_id INTEGER,
    p_reason TEXT, p_platform_institution_id INTEGER DEFAULT NULL, p_valid_days INTEGER DEFAULT 14 ) RETURNS UUID AS $$ DECLARE
    c_apt_branch_reactivation CONSTANT SMALLINT := 25; c_role_user CONSTANT SMALLINT := 0; v_branch institution_branches%ROWTYPE;
    v_platform_inst_id INTEGER; v_threshold NUMERIC(5,4); v_approval UUID; v_voters INTEGER; BEGIN
    IF COALESCE(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'Askıdan cikarma gerekçesi zorunludur!'; END IF;
    SELECT * INTO v_branch FROM institution_branches WHERE id = p_branch_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Şube bulunamadı: %', p_branch_id; END IF;
    IF v_branch.is_active THEN RAISE EXCEPTION 'Şube askida değil'; END IF;
    IF v_branch.reactivation_approval_id IS NOT NULL THEN RAISE EXCEPTION 'Bu şube için bekleyen askıdan cikarma başvurusu var!'; END IF;
    IF p_platform_institution_id IS NOT NULL THEN v_platform_inst_id := p_platform_institution_id; ELSE
        SELECT i.id INTO v_platform_inst_id FROM institutions i JOIN institution_licenses l ON l.institution_id = i.id
        WHERE l.license_type = 0 AND l.license_status = 0 AND i.is_active LIMIT 1;
        IF v_platform_inst_id IS NULL THEN RAISE EXCEPTION 'Platform kurumu yok'; END IF; END IF;
    IF NOT EXISTS ( SELECT 1 FROM institution_shareholders WHERE institution_id = v_platform_inst_id
        AND user_id = p_initiated_by_user_id AND is_active AND board_member ) THEN RAISE EXCEPTION
        'Şube askıya alma yalnızca platform kuruluşunun aktif kurul üyeleri tarafından başlatılabilir! user_id: %',
        p_initiated_by_user_id; END IF; SELECT board_approval_threshold INTO v_threshold
        FROM institutions WHERE id = v_platform_inst_id; SELECT * INTO v_branch FROM institution_branches
        WHERE id = p_branch_id AND institution_id = p_institution_id FOR UPDATE;
     IF NOT FOUND THEN RAISE EXCEPTION 'Şube bulunamadı veya bu kuruma ait değil! branch_id: %, institution_id: %',
        p_branch_id, p_institution_id; END IF;
    INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold, request_data, expires_at)
    VALUES (p_initiated_by_user_id, c_role_user, c_apt_branch_reactivation, v_threshold, jsonb_build_object(
        'branch_id', p_branch_id, 'institution_id', v_branch.institution_id, 'reason', p_reason, 'voter_institution_id',
        v_platform_inst_id ), CURRENT_TIMESTAMP + make_interval(days => p_valid_days)) RETURNING id INTO v_approval;
    INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight)
    SELECT v_approval, s.user_id, 0, 1.0000 FROM institution_shareholders s WHERE s.institution_id = v_platform_inst_id
        AND s.is_active AND s.board_member AND NOT fn_is_user_affiliated_with_institution(s.user_id, v_branch.institution_id);
    SELECT count(*) INTO v_voters FROM approval_eligible_voters WHERE approval_id = v_approval;
    IF v_voters = 0 THEN RAISE EXCEPTION 'Oy kullanabilecek platform kurul üyesi yok'; END IF;
    UPDATE approvals SET total_weight = v_voters WHERE id = v_approval; UPDATE institution_branches
        SET reactivation_approval_id = v_approval WHERE id = p_branch_id; INSERT INTO approval_votes
        (approval_id, voter_id, voter_type, vote, comment) VALUES (v_approval, p_initiated_by_user_id, 1, true,
        'Şube askıdan cikarma, otomatik onay oyu'); RETURN v_approval; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_provision_branch_reactivation( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    c_action_reactivate CONSTANT SMALLINT := 1; v_branch_id UUID; v_institution_id INTEGER;
    v_branch institution_branches%ROWTYPE; v_reason TEXT;
    v_reviewer INTEGER; BEGIN SELECT (request_data->>'branch_id')::uuid, (request_data->>'institution_id')::int,
    request_data->>'reason' INTO v_branch_id, v_institution_id, v_reason FROM approvals WHERE id = p_approval_id;
    SELECT * INTO v_branch FROM institution_branches WHERE id = v_branch_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Şube bulunamadı: %', v_branch_id; END IF;
    IF v_branch.is_active THEN RAISE EXCEPTION 'Şube zaten aktif'; END IF; SELECT voter_id INTO v_reviewer
    FROM approval_votes WHERE approval_id = p_approval_id AND vote = true ORDER BY voted_at LIMIT 1;
    IF v_reviewer IS NULL THEN v_reviewer := (SELECT requester_root_id FROM approvals WHERE id = p_approval_id); END IF;
    UPDATE institution_branches SET is_active = true, suspension_reason = NULL, suspended_at = CURRENT_TIMESTAMP,
        suspended_by_user_id = NULL, updated_at = CURRENT_TIMESTAMP WHERE id = v_branch_id;
    INSERT INTO branch_suspension_log (branch_id, institution_id, approval_id, action_type,
         previous_status, new_status, reason, performed_by_user_id) VALUES
        (v_branch_id, v_institution_id, p_approval_id, c_action_reactivate, false, true, v_reason, v_reviewer); END; $$ LANGUAGE plpgsql;

COMMIT;