-- ============================================================================
-- 109_verification_functions.sql
-- Doğrulama gereksinimleri, yetkili onaylayıcı kontrolü, başvuru sahibi
-- doğrulaması, doğrulama seviyesi guard'ları, A1/A2 otomatik tetikleyicileri,
-- C1 oturum doğrulaması.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Doğrulama gereksinimleri: işlem türü (+ ülke) için tanımlı tüm seviyeler kullanıcıda geçerli olmalı
CREATE OR REPLACE FUNCTION fn_assert_verification_requirements(p_user_id INTEGER, p_operation_type SMALLINT, p_country_code SMALLINT,
    p_fail_if_unconfigured BOOLEAN DEFAULT TRUE ) RETURNS VOID AS $$
    DECLARE c_level_valid CONSTANT SMALLINT := 0;
    r RECORD; v_configured BOOLEAN := FALSE; BEGIN FOR r IN SELECT DISTINCT required_level FROM verification_requirements
        WHERE operation_type = p_operation_type AND is_active AND (country_code IS NULL OR country_code = p_country_code)
          AND effective_from <= CURRENT_DATE AND (effective_until IS NULL OR effective_until >= CURRENT_DATE)
        ORDER BY required_level LOOP v_configured := TRUE; IF NOT EXISTS ( SELECT 1 FROM user_verification_levels
            WHERE user_id = p_user_id AND level_status = c_level_valid AND verification_level >= r.required_level
              AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP) ) THEN RAISE EXCEPTION
            'Bu işlem için kimlik doğrulama seviyeniz yetersiz (gereken seviye: %). Önce doğrulamanızı tamamlayın.',
            r.required_level; END IF; END LOOP; IF NOT v_configured AND p_fail_if_unconfigured THEN RAISE EXCEPTION
        'Bu işlem için doğrulama gereksinimi tanımlı değil (verification_requirements), işlem yapılamaz! operation_type: %, ülke: %',
            p_operation_type, p_country_code; END IF; END; $$ LANGUAGE plpgsql STABLE;

-- Başvuruyu sonuçlandıran kullanıcı yetkili mi?
CREATE OR REPLACE FUNCTION fn_assert_reviewer_authorized( p_reviewer_user_id INTEGER,
    p_reviewer_institution_id INTEGER,
    p_permission_key SMALLINT, p_applicant_user_id INTEGER, p_subject_institution_id  INTEGER DEFAULT NULL
    ) RETURNS VOID AS $$ BEGIN IF p_reviewer_user_id IS NULL OR p_reviewer_institution_id IS NULL THEN
     RAISE EXCEPTION 'Başvuruyu sonuçlandıran kullanıcı ve kurum bilgisi zorunludur!'; END IF;
    IF p_reviewer_user_id = p_applicant_user_id THEN RAISE EXCEPTION 'Kişi kendi başvurusunu sonuçlandıramaz! user_id: %', p_reviewer_user_id;
    END IF; IF NOT fn_user_has_permission(p_reviewer_user_id, p_reviewer_institution_id, p_permission_key) THEN
        RAISE EXCEPTION 'Bu başvuruyu sonuçlandırma yetkiniz yok veya kurumunuzun gerekli lisansı geçerli değil! user_id: %, institution_id: %',
            p_reviewer_user_id, p_reviewer_institution_id; END IF; IF p_subject_institution_id IS NOT NULL
       AND fn_is_user_affiliated_with_institution(p_reviewer_user_id, p_subject_institution_id) THEN
        RAISE EXCEPTION 'Çıkar çatışması: Karar veren kullanıcı, başvurunun ilgili olduğu kuruma bağlı! user_id: %, institution_id: %',
            p_reviewer_user_id, p_subject_institution_id; END IF; END; $$ LANGUAGE plpgsql STABLE;

-- 1) ŞİRKET KURULUŞ BAŞVURUSU — başvuru açılırken doğrulama
CREATE OR REPLACE FUNCTION fn_check_applicant_is_verified() RETURNS TRIGGER AS $$ DECLARE
    c_app_pending CONSTANT SMALLINT := 0; c_op_company_formation CONSTANT SMALLINT := 4; BEGIN
    IF NEW.institution_formation_application_status <> c_app_pending OR NEW.created_institution_id IS NOT NULL THEN
        RAISE EXCEPTION 'Başvuru yalnızca bekleme durumunda ve sonuçsuz açılabilir!'; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = NEW.applicant_user_id AND is_active) THEN
        RAISE EXCEPTION 'Başvuran kullanıcı bulunamadı veya aktif değil: %', NEW.applicant_user_id; END IF;
    PERFORM fn_assert_verification_requirements(NEW.applicant_user_id, c_op_company_formation, NEW.country_code, TRUE);
    IF EXISTS (SELECT 1 FROM institutions WHERE tax_number = NEW.tax_number AND country_code = NEW.country_code) THEN RAISE EXCEPTION
        'Bu vergi numarasıyla kayıtlı bir kurum zaten var! ülke: %, vergi no: %', NEW.country_code, NEW.tax_number; END IF;
    IF EXISTS (SELECT 1 FROM media_assets WHERE id IN (NEW.incorporation_contract_media_id, NEW.trade_registry_gazette_media_id)
        AND owner_user_id <> NEW.applicant_user_id) THEN RAISE EXCEPTION
        'Başvurudaki belgeler başvuranın kendi yüklediği dosyalar olmalıdır!'; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- 2) ŞUBE AÇMA BAŞVURUSU — başvuru açılırken doğrulama
CREATE OR REPLACE FUNCTION fn_check_branch_application_authority() RETURNS TRIGGER AS $$ DECLARE c_app_pending CONSTANT SMALLINT := 0;
    c_op_branch_opening CONSTANT SMALLINT := 5;
    v_inst institutions%ROWTYPE; BEGIN IF NEW.institution_branch_application_status <> c_app_pending
    OR NEW.created_branch_id IS NOT NULL THEN RAISE EXCEPTION 'Başvuru yalnızca bekleme durumunda ve sonuçsuz açılabilir!'; END IF;
    SELECT * INTO v_inst FROM institutions WHERE id = NEW.institution_id;
    IF NOT FOUND OR NOT v_inst.is_active THEN RAISE EXCEPTION 'Kurum bulunamadı veya aktif değil: %', NEW.institution_id; END IF;
    IF NOT EXISTS ( SELECT 1 FROM institution_shareholders WHERE institution_id = NEW.institution_id
    AND user_id = NEW.applicant_user_id AND is_active AND board_member ) THEN RAISE EXCEPTION
        'Şube açılış başvurusu sadece kurumun aktif yönetim kurulu üyeleri tarafından yapılabilir. user_id: %, institution_id: %',
            NEW.applicant_user_id, NEW.institution_id; END IF;
    IF EXISTS (SELECT 1 FROM institution_branches WHERE institution_id = NEW.institution_id AND branch_code = NEW.branch_code)
    THEN RAISE EXCEPTION 'Bu şube kodu kurumda zaten kullanılıyor: %', NEW.branch_code; END IF;
    IF NEW.country_code <> v_inst.country_code THEN IF COALESCE(btrim(NEW.local_tax_number), '') = '' THEN
            RAISE EXCEPTION 'Yurt dışı şube için yerel vergi numarası (local_tax_number) zorunludur!'; END IF;
        IF EXISTS (SELECT 1 FROM institution_branches WHERE country_code = NEW.country_code
        AND local_tax_number = NEW.local_tax_number) THEN RAISE EXCEPTION
        'Bu yerel vergi numarası ülkede zaten bir şubeye kayıtlı: %', NEW.local_tax_number; END IF; END IF;
    PERFORM fn_assert_verification_requirements(NEW.applicant_user_id, c_op_branch_opening, NEW.country_code, FALSE);
    IF EXISTS (SELECT 1 FROM media_assets WHERE id IN (NEW.address_proof_media_id, NEW.local_registration_media_id)
        AND owner_user_id <> NEW.applicant_user_id) THEN RAISE EXCEPTION
        'Başvurudaki belgeler başvuranın kendi yüklediği dosyalar olmalıdır!'; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- 5) B1/B2/C1 GUARD — sıralı seviye ve ülke/oturum zorunluluğu
CREATE OR REPLACE FUNCTION fn_guard_verification_level_insert() RETURNS TRIGGER AS $$ DECLARE v_has_b1 BOOLEAN;
    v_doc_type SMALLINT; v_session RECORD; BEGIN IF NEW.verification_level IN (0, 1) THEN RETURN NEW; END IF;
    IF NEW.verification_level = 2 THEN IF NEW.document_id IS NULL THEN RAISE EXCEPTION 'B1 için document_id zorunlu'; END IF;
        PERFORM 1 FROM user_country_documents WHERE id = NEW.document_id AND user_id = NEW.user_id AND verification_status = 1;
        IF NOT FOUND THEN RAISE EXCEPTION 'B1 için geçerli (onaylı) kimlik/ikamet belgesi gerekli (document_id = %)',
                NEW.document_id; END IF; RETURN NEW; END IF; IF NEW.verification_level = 3 THEN
        IF NEW.document_id IS NULL THEN RAISE EXCEPTION 'B2 için document_id zorunlu'; END IF; SELECT EXISTS (
            SELECT 1 FROM user_verification_levels WHERE user_id = NEW.user_id AND verification_level = 2 AND level_status = 0
               AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP) ) INTO v_has_b1; IF NOT v_has_b1 THEN
            RAISE EXCEPTION 'B2 için önce B1 doğrulaması tamamlanmalı (kümülatif seviye)'; END IF;
        SELECT document_type INTO v_doc_type FROM user_country_documents WHERE id = NEW.document_id AND user_id = NEW.user_id
           AND verification_status = 1; IF NOT FOUND THEN
            RAISE EXCEPTION 'B2 için geçerli (onaylı) pasaport/ikamet belgesi gerekli'; END IF; IF v_doc_type NOT IN (0, 2) THEN
            RAISE EXCEPTION 'B2 için belge türü PASSPORT veya RESIDENCE_PERMIT olmalı (şu an: %)', v_doc_type; END IF; RETURN NEW; END IF;
    IF NEW.verification_level = 4 THEN IF NEW.session_id IS NULL THEN RAISE EXCEPTION 'C1 için session_id zorunlu'; END IF;
        SELECT EXISTS ( SELECT 1 FROM user_verification_levels WHERE user_id = NEW.user_id AND verification_level = 2
        AND level_status = 0 AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP) ) INTO v_has_b1; IF NOT v_has_b1 THEN
            RAISE EXCEPTION 'C1 için önce B1 doğrulaması tamamlanmalı'; END IF;
        SELECT * INTO v_session FROM identity_verification_sessions WHERE id = NEW.session_id; IF NOT FOUND THEN
            RAISE EXCEPTION 'C1 session bulunamadı (session_id = %)', NEW.session_id; END IF;
            IF v_session.target_user_id <> NEW.user_id THEN
            RAISE EXCEPTION 'C1 session bu kullanıcıya ait değil (session.target_user_id = %, user_id = %)',
            v_session.target_user_id, NEW.user_id; END IF; IF v_session.session_status <> 1 THEN
            RAISE EXCEPTION 'C1 için tamamlanmış bir görüşme (session_status = 1) gerekli (şu an: %)',
            v_session.session_status; END IF; IF v_session.conducted_at IS NULL THEN
            RAISE EXCEPTION 'C1 session için conducted_at zorunlu'; END IF; RETURN NEW; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- 6) Kümülatif otomatik açma helper
CREATE OR REPLACE FUNCTION fn_ensure_verification_chain(p_user_id INTEGER, p_target_level SMALLINT) RETURNS VOID AS $$ BEGIN
    INSERT INTO user_verification_levels (user_id, verification_level, level_status, verified_at) VALUES (p_user_id, 0, 0,
    CURRENT_TIMESTAMP) ON CONFLICT (user_id, verification_level) WHERE level_status = 0 DO NOTHING;
    IF p_target_level IN (3, 4) THEN IF NOT EXISTS ( SELECT 1 FROM user_verification_levels
             WHERE user_id = p_user_id AND verification_level = 2 AND level_status = 0 ) THEN
            RAISE EXCEPTION 'Bu kullanıcı için B1 açık değil; önce B1 verin'; END IF; END IF; END; $$ LANGUAGE plpgsql;

-- 3) A1 OTOMATİK TRIGGER — email_verifications.verified_at SET olunca
CREATE OR REPLACE FUNCTION fn_emit_a1_on_email_verified() RETURNS TRIGGER AS $$ DECLARE v_user_active BOOLEAN; BEGIN
    IF NEW.verified_at IS NULL OR OLD.verified_at IS NOT NULL THEN RETURN NEW; END IF;
    SELECT is_active INTO v_user_active FROM users WHERE id = NEW.user_id; IF NOT FOUND THEN RETURN NEW; END IF;
    IF NOT EXISTS ( SELECT 1 FROM users WHERE id = NEW.user_id AND lower(email) = lower(NEW.email)
    ) THEN RETURN NEW;  END IF;
    INSERT INTO user_verification_levels (user_id, verification_level, level_status, verified_at) VALUES (NEW.user_id, 0, 0,
        CURRENT_TIMESTAMP) ON CONFLICT (user_id, verification_level) WHERE level_status = 0 DO NOTHING;
    UPDATE users SET is_active = true WHERE id = NEW.user_id AND is_active = false;
    RETURN NEW; END; $$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, nolbir_flutter;

-- 4) A2 OTOMATİK TRIGGER — phone_verifications.verified_at SET olunca
CREATE OR REPLACE FUNCTION fn_emit_a2_on_phone_verified() RETURNS TRIGGER AS $$ DECLARE
    v_user_email_verified BOOLEAN; BEGIN IF NEW.verified_at IS NULL OR OLD.verified_at IS NOT NULL THEN RETURN NEW; END IF;
    SELECT EXISTS ( SELECT 1 FROM user_verification_levels WHERE user_id = NEW.user_id AND verification_level = 0
        AND level_status = 0 AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP)
    ) INTO v_user_email_verified; IF NOT v_user_email_verified THEN
        RETURN NEW; END IF;
    IF NOT EXISTS ( SELECT 1 FROM users WHERE id = NEW.user_id AND phone_no = NEW.phone_no
    ) THEN RETURN NEW; END IF; INSERT INTO user_verification_levels
        (user_id, verification_level, level_status, verified_at) VALUES (NEW.user_id, 1, 0, CURRENT_TIMESTAMP)
    ON CONFLICT (user_id, verification_level) WHERE level_status = 0 DO NOTHING;
    RETURN NEW; END; $$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, nolbir_flutter;

-- C1 session doğrulama trigger'ı
CREATE OR REPLACE FUNCTION fn_validate_identity_session() RETURNS TRIGGER AS $$ DECLARE c_tier_c1 CONSTANT SMALLINT := 4; BEGIN
    IF NEW.target_verification_tier <> c_tier_c1 THEN
        RAISE EXCEPTION 'identity_verification_sessions yalnızca C1 için kullanılır (target_verification_tier = 4, gelen: %)',
            NEW.target_verification_tier; END IF;
    IF NEW.conducted_by_user_id = NEW.target_user_id THEN RAISE EXCEPTION
        'Kendi C1 görüşmenizi yürütemezsiniz (conducted_by_user_id = target_user_id = %)', NEW.target_user_id; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = NEW.conducted_by_user_id AND is_active) THEN RAISE EXCEPTION
        'Görüşmeyi yürüten kullanıcı bulunamadı veya aktif değil: %', NEW.conducted_by_user_id; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = NEW.target_user_id AND is_active) THEN RAISE EXCEPTION
        'Hedef kullanıcı bulunamadı veya aktif değil: %', NEW.target_user_id; END IF;
    IF NEW.verification_method = 0 AND NEW.branch_id IS NULL THEN RAISE EXCEPTION 'IN_PERSON görüşme için branch_id zorunlu'; END IF;
    IF NEW.verification_method = 1 AND NEW.branch_id IS NOT NULL THEN RAISE EXCEPTION 'LIVE_CALL görüşme için branch_id NULL olmalı'; END IF;
    IF NEW.branch_id IS NOT NULL THEN PERFORM 1 FROM institution_branches
        WHERE id = NEW.branch_id AND is_active AND verified_at IS NOT NULL; IF NOT FOUND THEN
            RAISE EXCEPTION 'Şube bulunamadı, doğrulanmamış veya aktif değil: %', NEW.branch_id; END IF; END IF;
    IF NEW.session_status = 1 AND NEW.conducted_at IS NULL THEN RAISE EXCEPTION 'Tamamlanmış görüşme için conducted_at zorunlu'; END IF;
    RETURN NEW; END; $$ LANGUAGE plpgsql;

-- Süresi dolmuş / doğrulanmamış pending_registrations satırlarını temizler.
-- Periyodik job (media_cleanup benzeri) veya requestRegistrationCode içinde
-- çağrılabilir. Aynı email için yeni kod istenince eski bekleyenler iptal edilir.
CREATE OR REPLACE FUNCTION fn_cleanup_pending_registrations(p_email VARCHAR DEFAULT NULL) RETURNS INTEGER AS $$ DECLARE 
    v_deleted INTEGER; BEGIN IF p_email IS NOT NULL THEN
        -- Aynı email için yeni kod istenince eski bekleyenleri iptal et
        UPDATE pending_registrations SET verified_at = CURRENT_TIMESTAMP WHERE lower(email) = lower(p_email) 
        AND verified_at IS NULL; GET DIAGNOSTICS v_deleted = ROW_COUNT; RETURN v_deleted; END IF;
    -- Genel temizlik: süresi dolmuş ve doğrulanmamış
    DELETE FROM pending_registrations WHERE verified_at IS NULL AND expires_at < CURRENT_TIMESTAMP;
    GET DIAGNOSTICS v_deleted = ROW_COUNT; RETURN v_deleted; END; $$ LANGUAGE plpgsql;
COMMENT ON FUNCTION fn_cleanup_pending_registrations IS
    'pending_registrations temizliği: e-posta verilirse o e-postanın bekleyen kodlarını iptal eder, verilmezse süresi dolmuşları siler.';



COMMIT;