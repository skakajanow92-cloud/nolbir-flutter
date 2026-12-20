-- ============================================================================
-- 112_approve_formation_functions.sql
-- Kurum kuruluş onaylama (institution + merkez şube + cüzdan + partner_banks)
-- ve formation sonrası founder bootstrap trigger fonksiyonu.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Onay: kurum + merkez şube + kurum cüzdanı oluşur
CREATE OR REPLACE FUNCTION fn_approve_institution_formation( p_application_id UUID, p_reviewer_user_id INTEGER,
    p_reviewer_institution_id INTEGER, p_currency SMALLINT DEFAULT NULL) RETURNS INTEGER AS $$ DECLARE
    c_app_pending CONSTANT SMALLINT := 0; c_app_approved CONSTANT SMALLINT := 1;
    c_op_company_formation CONSTANT SMALLINT := 4; c_perm_approve_formation CONSTANT SMALLINT := 3008;
    c_wallet_institution CONSTANT SMALLINT := 1; c_scan_clean CONSTANT SMALLINT := 1;
    v_app institution_formation_applications%ROWTYPE; v_cur SMALLINT; v_n INTEGER; v_cur_ok BOOLEAN;
    v_inst_id INTEGER; v_i INTEGER; r_pb RECORD; v_lb licensed_banks%ROWTYPE; BEGIN
    SELECT * INTO v_app FROM institution_formation_applications
    WHERE id = p_application_id FOR UPDATE; IF NOT FOUND THEN
        RAISE EXCEPTION 'Başvuru bulunamadı: %', p_application_id; END IF;
    IF v_app.institution_formation_application_status <> c_app_pending THEN
        RAISE EXCEPTION 'Bu başvuru zaten karara bağlanmış (durum: %)',
            v_app.institution_formation_application_status; END IF;
    PERFORM fn_assert_reviewer_authorized( p_reviewer_user_id, p_reviewer_institution_id,
        c_perm_approve_formation, v_app.applicant_user_id);
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = v_app.applicant_user_id AND is_active) THEN
        RAISE EXCEPTION 'Başvuran kullanıcı artık aktif değil: %', v_app.applicant_user_id; END IF;
    PERFORM fn_assert_verification_requirements(
        v_app.applicant_user_id, c_op_company_formation, v_app.country_code, TRUE );
    IF EXISTS (SELECT 1 FROM institutions WHERE tax_number = v_app.tax_number AND
        country_code = v_app.country_code) THEN RAISE EXCEPTION
        'Bu vergi numarasıyla kayıtlı bir kurum zaten var! ülke: %, vergi no: %', v_app.country_code, v_app.tax_number; END IF;
    IF EXISTS (SELECT 1 FROM media_assets WHERE id IN (v_app.incorporation_contract_media_id,
        v_app.trade_registry_gazette_media_id) AND scan_result IS DISTINCT FROM c_scan_clean) THEN
        RAISE EXCEPTION 'Başvuru belgelerinin güvenlik taraması henüz tamamlanmadı veya temiz değil!'; END IF;
    v_cur := COALESCE(p_currency, v_app.currency_code); IF v_cur IS NULL THEN
        SELECT count(DISTINCT accepted_currency), min(accepted_currency)
        INTO v_n, v_cur FROM government_tax_authorities
        WHERE country_code = v_app.country_code AND is_active; IF v_n <> 1 THEN RAISE EXCEPTION
        'Kurumun para birimi belirtilmeli (ülkede tek vergi dairesi para birimi bulunamadı)!'; END IF; END IF;
        SELECT (is_active AND wallet_columns_provisioned) INTO v_cur_ok FROM supported_currencies
        WHERE currency_code = v_cur;
    IF NOT FOUND OR NOT v_cur_ok THEN RAISE EXCEPTION 'Para birimi desteklenmiyor: %', v_cur; END IF;
    INSERT INTO institutions ( institution_name, tax_number, tax_office, legal_form, country_code,
        registration_number, incorporation_contract_media_id, trade_registry_gazette_media_id,
        board_approval_threshold, currency, is_verified, verified_by_user_id) VALUES (
        v_app.institution_name, v_app.tax_number, v_app.tax_office, v_app.legal_form,
        v_app.country_code, v_app.registration_number,
        v_app.incorporation_contract_media_id, v_app.trade_registry_gazette_media_id,
        v_app.board_approval_threshold, v_cur, true, p_reviewer_user_id ) RETURNING id INTO v_inst_id;
    INSERT INTO institution_branches ( institution_id, branch_code, branch_name, country_code, manager_user_id,
        requested_by_user_id, institution_branch_address, is_headquarters, latitude, longitude, verified_at) VALUES (
        v_inst_id, 'HQ', LEFT(v_app.institution_name || ' - Merkez', 150),
        v_app.country_code, v_app.applicant_user_id, v_app.applicant_user_id,
        v_app.office_address, true, v_app.office_latitude, v_app.office_longitude, CURRENT_TIMESTAMP );
    INSERT INTO wallets ( wallet_type, institution_id, wallet_number, currency ) VALUES (
        c_wallet_institution, v_inst_id,'INS-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 18)), v_cur );
    IF v_app.wallet_currencies IS NOT NULL AND array_length(v_app.wallet_currencies, 1) > 0 THEN
        FOR v_i IN 1..array_length(v_app.wallet_currencies, 1) LOOP
            IF v_app.wallet_currencies[v_i] <> v_cur THEN INSERT INTO wallets (
                    wallet_type, institution_id, wallet_number, currency ) VALUES ( c_wallet_institution, v_inst_id,
                    'INS-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 18)),
                    v_app.wallet_currencies[v_i] ) ON CONFLICT DO NOTHING; END IF; END LOOP; END IF;
    IF v_app.partner_banks IS NOT NULL AND jsonb_array_length(v_app.partner_banks) > 0 THEN
        FOR r_pb IN SELECT * FROM jsonb_to_recordset(v_app.partner_banks) AS x( licensed_bank_id INTEGER,
            bank_license_media_id UUID, valid_from DATE, valid_until DATE, notes TEXT ) LOOP
            SELECT * INTO v_lb FROM licensed_banks
            WHERE id = r_pb.licensed_bank_id AND is_active; IF NOT FOUND THEN
                RAISE EXCEPTION 'Lisanslı banka bulunamadı veya pasif: %', r_pb.licensed_bank_id; END IF;
            INSERT INTO partner_banks ( contracting_institution_id, bank_name, country_code,
                bank_license_number, bank_license_type, licensed_bank_id, agreement_media_id,
                partner_bank_status, valid_from, valid_until, created_by_user_id) VALUES (
                v_inst_id, v_lb.bank_name, v_lb.country_code, v_lb.bank_license_number, v_lb.bank_license_type,
                r_pb.licensed_bank_id, r_pb.bank_license_media_id, CASE WHEN r_pb.bank_license_media_id IS NOT NULL THEN 1 ELSE 0 END,
                COALESCE(r_pb.valid_from, CURRENT_DATE), r_pb.valid_until, p_reviewer_user_id)
            ON CONFLICT (contracting_institution_id, country_code, bank_license_number) DO NOTHING; END LOOP; END IF;
    UPDATE institution_formation_applications SET institution_formation_application_status = c_app_approved,
        reviewed_by_user_id = p_reviewer_user_id, reviewed_at = CURRENT_TIMESTAMP,created_institution_id = v_inst_id,
        currency_code = v_cur WHERE id = p_application_id; RETURN v_inst_id; END; $$ LANGUAGE plpgsql;

-- Şirket kurma başvurusu sonuçlanıp kurum oluşunca otomatik çağır
CREATE OR REPLACE FUNCTION fn_formation_application_bootstrap_founder() RETURNS TRIGGER AS $$ DECLARE v_partners JSONB;
    v_count INTEGER; BEGIN
    IF OLD.created_institution_id IS NULL AND NEW.created_institution_id IS NOT NULL THEN
        v_partners := NEW.partners; v_count := COALESCE(jsonb_array_length(v_partners), 0); IF v_count = 0 THEN
            v_partners := jsonb_build_array(jsonb_build_object( 'user_id', NEW.applicant_user_id,
            'share_percentage', 1.00000000, 'position_type', 3, 'board_member', true )); END IF;
        PERFORM fn_bootstrap_institution_founder_v2( NEW.created_institution_id, v_partners );
    END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

COMMIT;