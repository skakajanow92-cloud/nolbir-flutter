-- ============================================================================
-- 107_compliance_functions.sql
-- Kurum uyum kontrolü ve çıkar çatışması kontrolü.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

CREATE OR REPLACE FUNCTION fn_check_institution_compliance(p_institution_id INTEGER,p_branch_id UUID,
    p_category_code  SMALLINT,p_record_results BOOLEAN DEFAULT TRUE ) RETURNS BOOLEAN AS $$ DECLARE
    c_res_warning CONSTANT SMALLINT := 1; c_res_pass CONSTANT SMALLINT := 0; c_res_fail CONSTANT SMALLINT := 2;
    c_rule_requires_license CONSTANT SMALLINT := 0;
    c_rule_requires_permit  CONSTANT SMALLINT := 1;
    c_lic_active            CONSTANT SMALLINT := 0;
    c_permit_verified       CONSTANT SMALLINT := 1;
    r_rule RECORD; v_inst_active BOOLEAN; v_result SMALLINT; v_reason TEXT; v_type SMALLINT; v_all_passed  BOOLEAN := true; BEGIN
    SELECT is_active INTO v_inst_active FROM institutions WHERE id = p_institution_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Kurum bulunamadı: %', p_institution_id; END IF;
    IF p_branch_id IS NOT NULL AND NOT EXISTS ( SELECT 1 FROM institution_branches WHERE id = p_branch_id AND institution_id = p_institution_id
    ) THEN RAISE EXCEPTION 'Şube bu kuruma ait değil! institution_id: %, branch_id: %', p_institution_id, p_branch_id; END IF;
    IF NOT v_inst_active THEN RETURN false; END IF; FOR r_rule IN SELECT * FROM institution_operating_rules
        WHERE (category_code IS NULL OR category_code = p_category_code) AND is_active AND is_mandatory ORDER BY id LOOP
        v_result := c_res_warning; v_reason := 'Bu rule_key için değerlendirici tanımlı değil';
        IF r_rule.rule_key = c_rule_requires_license THEN IF (r_rule.rule_value ->> 'license_type') ~ '^\d+$' THEN
            v_type := (r_rule.rule_value ->> 'license_type')::SMALLINT; IF EXISTS ( SELECT 1 FROM institution_licenses
            WHERE institution_id = p_institution_id AND license_type = v_type AND license_status = c_lic_active
                AND valid_from <= CURRENT_DATE AND (valid_until IS NULL OR valid_until >= CURRENT_DATE)) THEN
                    v_result := c_res_pass;  v_reason := 'Geçerli lisans mevcut'; ELSE
                    v_result := c_res_fail;  v_reason := 'Gerekli lisans yok veya geçerli değil (license_type ' || v_type || ')';
                END IF; ELSE v_reason := 'rule_value.license_type eksik veya sayısal değil'; END IF;
        ELSIF r_rule.rule_key = c_rule_requires_permit THEN
            IF (r_rule.rule_value ->> 'permit_type') ~ '^\d+$' THEN v_type := (r_rule.rule_value ->> 'permit_type')::SMALLINT;
                IF EXISTS ( SELECT 1 FROM institution_business_permits WHERE institution_id = p_institution_id
                      AND permit_type = v_type AND verification_status = c_permit_verified
                      AND (branch_id IS NULL OR branch_id = p_branch_id) AND (valid_from  IS NULL OR valid_from  <= CURRENT_DATE)
                      AND (valid_until IS NULL OR valid_until >= CURRENT_DATE) ) THEN
                    v_result := c_res_pass;  v_reason := 'Onaylı ve geçerli izin mevcut'; ELSE
                    v_result := c_res_fail;  v_reason := 'Gerekli izin yok, onaylı değil veya süresi dolmuş (permit_type ' || v_type || ')';
                END IF; ELSE v_reason := 'rule_value.permit_type eksik veya sayısal değil'; END IF; END IF;
        IF p_record_results THEN INSERT INTO institution_compliance_checks (institution_id, branch_id, rule_id, check_result, details)
        VALUES (p_institution_id, p_branch_id, r_rule.id, v_result, jsonb_build_object('rule_key', r_rule.rule_key, 'reason', v_reason)); END IF;
        IF v_result <> c_res_pass THEN v_all_passed := false; END IF; END LOOP; RETURN v_all_passed; END; $$ LANGUAGE plpgsql;

-- 5) UYUM KONTROLÜ KAYDINDA ÇIKAR ÇATIŞMASI BARİYERİ
CREATE OR REPLACE FUNCTION fn_check_compliance_conflict() RETURNS TRIGGER AS $$ BEGIN
    IF NEW.recorded_by_user_id IS NOT NULL AND fn_is_user_affiliated_with_institution(NEW.recorded_by_user_id, NEW.institution_id) THEN
        RAISE EXCEPTION 'Çıkar çatışması: Kaydı giren kullanıcı, uyum kontrolü yapılan kuruma bağlı! user_id: %, institution_id: %',
            NEW.recorded_by_user_id, NEW.institution_id; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

COMMIT;