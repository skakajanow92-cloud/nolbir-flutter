-- ============================================================================
-- 113_branch_application_functions.sql
-- Şube açma başvurusu, iç/dış onay provision, şube onaylama,
-- şube vergi hesapları, şube doğrulama kontrolü.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- 2) ŞUBE AÇMA BAŞVURUSU — açma
CREATE OR REPLACE FUNCTION fn_open_branch_opening_application( p_branch_app_id UUID, p_applicant_user_id INTEGER,
    p_institution_id INTEGER, p_valid_days INTEGER DEFAULT 30 ) RETURNS UUID AS $$ DECLARE c_apt_branch_opening CONSTANT SMALLINT := 1;
    c_role_user CONSTANT SMALLINT := 0; v_inst institutions%ROWTYPE;
    v_branch_app institution_branch_applications%ROWTYPE; v_approval UUID; v_voters INTEGER; BEGIN
    SELECT * INTO v_inst FROM institutions WHERE id = p_institution_id;
    IF NOT FOUND OR NOT v_inst.is_active THEN RAISE EXCEPTION 'Kurum bulunamadı veya aktif değil: %', p_institution_id; END IF;
    SELECT * INTO v_branch_app FROM institution_branch_applications
        WHERE id = p_branch_app_id AND institution_id = p_institution_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Branch application bulunamadı veya kuruma ait değil: %', p_branch_app_id; END IF;
    IF v_branch_app.institution_branch_application_status <> 0 THEN RAISE EXCEPTION
        'Branch application zaten sonuçlanmış (durum: %)', v_branch_app.institution_branch_application_status; END IF;
    INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold, request_data, expires_at)
    VALUES (p_applicant_user_id, c_role_user, c_apt_branch_opening, v_inst.board_approval_threshold, jsonb_build_object(
        'branch_application_id', p_branch_app_id, 'institution_id', p_institution_id ),
        CURRENT_TIMESTAMP + make_interval(days => p_valid_days)) RETURNING id INTO v_approval;
    INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight)
    SELECT v_approval, user_id, 0, 1.0000 FROM institution_shareholders WHERE institution_id = p_institution_id
        AND is_active AND board_member; SELECT count(*) INTO v_voters FROM approval_eligible_voters
        WHERE approval_id = v_approval;
    IF v_voters = 0 THEN RAISE EXCEPTION 'Kurumda oy kullanabilecek yönetim kurulu üyesi yok! institution_id: %',
        p_institution_id; END IF; UPDATE approvals SET total_weight = v_voters WHERE id = v_approval;
    UPDATE institution_branch_applications SET internal_approval_id = v_approval WHERE id = p_branch_app_id;
    RETURN v_approval; END; $$ LANGUAGE plpgsql;

-- İç onay provision: dış onay aç
CREATE OR REPLACE FUNCTION fn_provision_branch_opening_internal( p_approval_id UUID) RETURNS VOID AS $$ DECLARE
    c_apt_platform_approval CONSTANT SMALLINT := 15; c_role_user CONSTANT SMALLINT := 0; v_branch_app_id UUID;
    v_branch_app institution_branch_applications%ROWTYPE; v_platform_inst_id INTEGER; v_external_approval UUID;
    v_voters INTEGER; BEGIN SELECT (request_data->>'branch_application_id')::uuid INTO v_branch_app_id
        FROM approvals WHERE id = p_approval_id; SELECT * INTO v_branch_app FROM institution_branch_applications
        WHERE id = v_branch_app_id FOR UPDATE; IF NOT FOUND THEN
        RAISE EXCEPTION 'Branch application bulunamadı: %', v_branch_app_id; END IF;
    SELECT i.id INTO v_platform_inst_id FROM institutions i JOIN institution_licenses l ON l.institution_id = i.id
    WHERE l.license_type = 0 AND l.license_status = 0 AND i.is_active LIMIT 1;
    IF v_platform_inst_id IS NULL THEN RAISE EXCEPTION 'Platform kurumu yok'; END IF;
    INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold,
        request_data, expires_at) VALUES (v_branch_app.applicant_user_id, c_role_user, c_apt_platform_approval, 0.5000,
        jsonb_build_object('branch_application_id', v_branch_app_id,'internal_approval_id', p_approval_id),
        CURRENT_TIMESTAMP + INTERVAL '14 days') RETURNING id INTO v_external_approval;
    INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight)
    SELECT v_external_approval, s.user_id, 0, 1.0000 FROM institution_shareholders s
        WHERE s.institution_id = v_platform_inst_id AND s.is_active AND s.board_member;
    SELECT count(*) INTO v_voters FROM approval_eligible_voters WHERE approval_id = v_external_approval;
    UPDATE approvals SET total_weight = v_voters WHERE id = v_external_approval; UPDATE institution_branch_applications
    SET external_approval_id = v_external_approval WHERE id = v_branch_app_id; END; $$ LANGUAGE plpgsql;

-- Dış onay provision: şubeyi oluştur
CREATE OR REPLACE FUNCTION fn_provision_branch_opening_external( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    v_branch_app_id UUID; v_branch_app institution_branch_applications%ROWTYPE; v_platform_reviewer_id INTEGER;
    v_branch_id UUID; v_inst institutions%ROWTYPE; BEGIN SELECT (request_data->>'branch_application_id')::uuid
        INTO v_branch_app_id FROM approvals WHERE id = p_approval_id;
    SELECT * INTO v_branch_app FROM institution_branch_applications WHERE id = v_branch_app_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Branch application bulunamadı: %', v_branch_app_id; END IF;
    IF v_branch_app.institution_branch_application_status <> 0 THEN RAISE EXCEPTION
        'Branch application zaten sonuçlanmış'; END IF; SELECT voter_id INTO v_platform_reviewer_id
        FROM approval_votes WHERE approval_id = p_approval_id AND vote = true ORDER BY voted_at LIMIT 1;
    INSERT INTO institution_branches (institution_id, branch_code, branch_name, country_code,
        requested_by_user_id, institution_branch_address, latitude, longitude, address_proof_media_id,
        local_tax_number, local_tax_office, local_registration_number, local_registration_media_id, verified_at, is_active) VALUES
        (v_branch_app.institution_id, v_branch_app.branch_code, v_branch_app.branch_name,
        v_branch_app.country_code, v_branch_app.applicant_user_id,
        v_branch_app.address, v_branch_app.latitude, v_branch_app.longitude,
        v_branch_app.address_proof_media_id, v_branch_app.local_tax_number,
        v_branch_app.local_tax_office, v_branch_app.local_registration_number,
        v_branch_app.local_registration_media_id, CURRENT_TIMESTAMP, true) RETURNING id INTO v_branch_id;
    SELECT * INTO v_inst FROM institutions WHERE id = v_branch_app.institution_id;
    IF v_branch_app.country_code <> v_inst.country_code THEN PERFORM fn_setup_branch_tax_accounts(
        v_branch_id, v_branch_app.institution_id, v_branch_app.country_code, 0::smallint, v_inst.currency ); END IF;
    UPDATE institution_branch_applications SET institution_branch_application_status = 1,
        reviewed_by_user_id = v_platform_reviewer_id, reviewed_at = CURRENT_TIMESTAMP,
        created_branch_id = v_branch_id WHERE id = v_branch_app_id; END; $$ LANGUAGE plpgsql;

-- Onay: şubeyi doğrudan doğrulanmış olarak üretir
CREATE OR REPLACE FUNCTION fn_approve_branch_application( p_application_id UUID, p_reviewer_user_id INTEGER,
    p_reviewer_institution_id INTEGER ) RETURNS UUID AS $$ DECLARE
    c_app_pending CONSTANT SMALLINT := 0; c_app_approved CONSTANT SMALLINT := 1;
    c_perm_approve_branch CONSTANT SMALLINT := 3009;
    c_scan_clean CONSTANT SMALLINT := 1; v_app institution_branch_applications%ROWTYPE;
    v_inst institutions%ROWTYPE; v_branch UUID; BEGIN SELECT * INTO v_app
    FROM institution_branch_applications WHERE id = p_application_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Başvuru bulunamadı: %', p_application_id; END IF;
    IF v_app.institution_branch_application_status <> c_app_pending THEN
        RAISE EXCEPTION 'Bu başvuru zaten karara bağlanmış (durum: %)', v_app.institution_branch_application_status; END IF;
    PERFORM fn_assert_reviewer_authorized(p_reviewer_user_id, p_reviewer_institution_id,
        c_perm_approve_branch, v_app.applicant_user_id, v_app.institution_id);
    SELECT * INTO v_inst FROM institutions WHERE id = v_app.institution_id FOR SHARE;
    IF NOT FOUND OR NOT v_inst.is_active THEN
        RAISE EXCEPTION 'Kurum artık aktif değil: %', v_app.institution_id; END IF;
    IF NOT EXISTS ( SELECT 1 FROM institution_shareholders WHERE institution_id = v_app.institution_id
        AND user_id = v_app.applicant_user_id AND is_active AND board_member ) THEN
        RAISE EXCEPTION 'Başvuran artık kurumun aktif yönetim kurulu üyesi değil!'; END IF;
    IF EXISTS (SELECT 1 FROM institution_branches WHERE institution_id = v_app.institution_id AND branch_code = v_app.branch_code) THEN
        RAISE EXCEPTION 'Bu şube kodu kurumda artık kullanılıyor: %', v_app.branch_code; END IF;
    IF v_app.local_tax_number IS NOT NULL AND EXISTS (
        SELECT 1 FROM institution_branches WHERE country_code = v_app.country_code AND local_tax_number = v_app.local_tax_number) THEN
        RAISE EXCEPTION 'Bu yerel vergi numarası ülkede artık bir şubeye kayıtlı: %', v_app.local_tax_number; END IF;
    IF EXISTS (SELECT 1 FROM media_assets WHERE id IN (v_app.address_proof_media_id, v_app.local_registration_media_id)
        AND scan_result IS DISTINCT FROM c_scan_clean) THEN RAISE EXCEPTION
        'Başvuru belgelerinin güvenlik taraması henüz tamamlanmadı veya temiz değil!'; END IF;
    INSERT INTO institution_branches ( institution_id, branch_code, branch_name, country_code, requested_by_user_id,
        institution_branch_address, latitude, longitude, address_proof_media_id, local_tax_number,
        local_tax_office, local_registration_number, local_registration_media_id, verified_at) VALUES ( v_app.institution_id,
        v_app.branch_code, v_app.branch_name, v_app.country_code, v_app.applicant_user_id, v_app.address,
        v_app.latitude, v_app.longitude, v_app.address_proof_media_id, v_app.local_tax_number,  v_app.local_tax_office,
        v_app.local_registration_number, v_app.local_registration_media_id, CURRENT_TIMESTAMP) RETURNING id INTO v_branch;
    UPDATE institution_branch_applications SET institution_branch_application_status = c_app_approved,
        reviewed_by_user_id = p_reviewer_user_id, reviewed_at = CURRENT_TIMESTAMP, created_branch_id = v_branch
    WHERE id = p_application_id; RETURN v_branch; END; $$ LANGUAGE plpgsql;

-- Şube için vergi hesapları (farklı ülke/eyalet)
CREATE OR REPLACE FUNCTION fn_setup_branch_tax_accounts(  p_branch_id UUID,  p_institution_id INTEGER,
    p_country_code SMALLINT, p_state_or_region SMALLINT, p_currency SMALLINT ) RETURNS VOID AS $$ DECLARE
    v_auth RECORD; v_chart_id INTEGER; BEGIN FOR v_auth IN SELECT * FROM government_tax_authorities
        WHERE country_code = p_country_code AND is_active AND accepted_currency = p_currency LOOP
        SELECT id INTO v_chart_id FROM chart_of_accounts WHERE institution_id = p_institution_id
            AND account_code = '2010' AND currency = p_currency LIMIT 1; IF v_chart_id IS NOT NULL THEN
            INSERT INTO branch_tax_accounts (branch_id, institution_id, government_tax_authority_id,
            chart_account_id, currency) VALUES (p_branch_id, p_institution_id, v_auth.id, v_chart_id, p_currency)
        ON CONFLICT (branch_id, government_tax_authority_id, currency) DO NOTHING; END IF; END LOOP; END; $$ LANGUAGE plpgsql;

-- Doğrulanmamış, kapatılmış veya askıdaki kuruma ait şube gerçek operasyon yapamaz
CREATE OR REPLACE FUNCTION fn_check_branch_verified() RETURNS TRIGGER AS $$ DECLARE v_verified_at TIMESTAMP WITH TIME ZONE;
    v_branch_active  BOOLEAN; v_institution_id INTEGER; v_inst_active BOOLEAN; BEGIN
    IF NEW.branch_id IS NULL THEN RETURN NEW; END IF;
    SELECT verified_at, is_active, institution_id INTO v_verified_at, v_branch_active, v_institution_id
    FROM institution_branches WHERE id = NEW.branch_id
    FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Şube bulunamadı! branch_id: %', NEW.branch_id; END IF;
    IF v_verified_at IS NULL THEN RAISE EXCEPTION 'Bu şube henüz doğrulanmamış! Doğrulanmadan operasyon yapılamaz. branch_id: %', NEW.branch_id;
    END IF; IF NOT v_branch_active THEN RAISE EXCEPTION 'Bu şube aktif değil (kapatılmış)! branch_id: %', NEW.branch_id; END IF;
    SELECT is_active INTO v_inst_active FROM institutions WHERE id = v_institution_id;
    IF NOT COALESCE(v_inst_active, false) THEN RAISE EXCEPTION 'Şubenin bağlı olduğu kurum aktif değil! institution_id: %, branch_id: %',
        v_institution_id, NEW.branch_id; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

COMMIT;