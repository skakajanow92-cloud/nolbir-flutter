-- ============================================================================
-- 124_permission_functions.sql
-- İzin/yetki motoru: lisans kontrolü, varsayılan pozisyon yetkileri,
-- yetki verme yetkisi kontrolü, etkin yetki sorgulama.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- 0) LİSANS KONTROLÜ: kurum, bu lisans türüne şu an geçerli biçimde sahip mi?
CREATE OR REPLACE FUNCTION fn_institution_has_license(p_institution_id INTEGER, p_license_type SMALLINT)
RETURNS BOOLEAN AS $$ DECLARE c_lic_active CONSTANT SMALLINT := 0; BEGIN IF p_license_type IS NULL THEN RETURN TRUE; END IF;
    RETURN EXISTS ( SELECT 1 FROM institution_licenses WHERE institution_id = p_institution_id AND license_type = p_license_type
        AND license_status = c_lic_active AND valid_from <= CURRENT_DATE
        AND (valid_until IS NULL OR valid_until >= CURRENT_DATE)); END; $$ LANGUAGE plpgsql STABLE;

-- 1) VARSAYILAN YETKİLER (pozisyon türüne göre, kurumun lisanslarıyla sınırlı)
CREATE OR REPLACE FUNCTION fn_apply_default_position_permissions(
    p_position_id INTEGER,
    p_position_type SMALLINT
) RETURNS VOID AS $$
DECLARE
    c_pos_salaried          CONSTANT SMALLINT := 0;
    c_pos_commission        CONSTANT SMALLINT := 1;
    c_pos_equity_partner    CONSTANT SMALLINT := 2;
    c_pos_managing_partner  CONSTANT SMALLINT := 3;
    v_institution_id INTEGER;
    v_preset_key VARCHAR(50);
    v_preset_id INTEGER;
    v_has_preset BOOLEAN := false;
BEGIN
    SELECT institution_id, preset_key INTO v_institution_id, v_preset_key
      FROM worker_institution_positions
     WHERE id = p_position_id AND is_active;
    IF NOT FOUND THEN RETURN; END IF;
    PERFORM set_config('nolbir.system_grant', '1', true);
    -- 1) Pozisyonun preset_key'i varsa ve preset aktifse → preset izinlerini uygula
    IF v_preset_key IS NOT NULL THEN
        SELECT id INTO v_preset_id FROM role_presets
         WHERE preset_key = v_preset_key AND is_active;
        IF FOUND THEN
            v_has_preset := true;
            INSERT INTO worker_position_permissions (position_id, permission_id, granted_by_user_id)
            SELECT p_position_id, c.id, NULL
              FROM role_preset_permissions rpp
              JOIN worker_permission_catalog c ON c.permission_key = rpp.permission_key AND c.is_active
             WHERE rpp.preset_id = v_preset_id
               AND rpp.is_active
               AND fn_institution_has_license(v_institution_id, c.required_license_type)
            ON CONFLICT (position_id, permission_id) DO NOTHING;
        END IF;
    END IF;
    -- 2) Preset yoksa eski davranışa düş (geriye uyumluluk)
    IF NOT v_has_preset THEN
        IF p_position_type IN (c_pos_equity_partner, c_pos_managing_partner) THEN
            -- Eski davranış: ortak pozisyonları için tüm katalog (lisans kontrolüyle)
            INSERT INTO worker_position_permissions (position_id, permission_id, granted_by_user_id)
            SELECT p_position_id, c.id, NULL
              FROM worker_permission_catalog c
             WHERE c.is_active
               AND fn_institution_has_license(v_institution_id, c.required_license_type)
            ON CONFLICT (position_id, permission_id) DO NOTHING;
        ELSIF p_position_type IN (c_pos_salaried, c_pos_commission) THEN
            -- Eski davranış: maaşlı/komisyonlu için is_default_for_employee=true olanlar
            INSERT INTO worker_position_permissions (position_id, permission_id, granted_by_user_id)
            SELECT p_position_id, c.id, NULL
              FROM worker_permission_catalog c
             WHERE c.is_active
               AND c.is_default_for_employee
               AND fn_institution_has_license(v_institution_id, c.required_license_type)
            ON CONFLICT (position_id, permission_id) DO NOTHING;
        END IF;
    END IF;

    PERFORM set_config('nolbir.system_grant', '', true);
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_trg_grant_default_position_permissions() RETURNS TRIGGER AS $$ BEGIN
    PERFORM fn_apply_default_position_permissions(NEW.id, NEW.position_type); RETURN NULL; END; $$ LANGUAGE plpgsql;

-- Pozisyon sonlanınca tüm yetkileri geri al
CREATE OR REPLACE FUNCTION fn_revoke_permissions_on_position_end() RETURNS TRIGGER AS $$ BEGIN
    UPDATE worker_position_permissions SET is_active = false, revoked_at = CURRENT_TIMESTAMP, revoked_by_user_id = NULL
    WHERE position_id = NEW.id AND is_active; RETURN NULL; END; $$ LANGUAGE plpgsql;

-- Kurum yeni lisans alınca (veya lisans yeniden aktifleşince) aktif pozisyonların varsayılan yetkilerini tamamla
CREATE OR REPLACE FUNCTION fn_apply_institution_default_permissions(p_institution_id INTEGER)
    RETURNS VOID AS $$ DECLARE r RECORD; BEGIN FOR r IN SELECT id, position_type FROM worker_institution_positions
             WHERE institution_id = p_institution_id AND is_active ORDER BY id LOOP
        PERFORM fn_apply_default_position_permissions(r.id, r.position_type); END LOOP; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_trg_license_permission_sync() RETURNS TRIGGER AS $$ BEGIN
    PERFORM fn_apply_institution_default_permissions(NEW.institution_id); RETURN NULL; END; $$ LANGUAGE plpgsql;

-- 2) EK YETKİ VERME YETKİSİ KONTROLÜ
CREATE OR REPLACE FUNCTION fn_check_permission_grant_authority() RETURNS TRIGGER AS $$ DECLARE
    v_pos  worker_institution_positions%ROWTYPE; v_perm worker_permission_catalog%ROWTYPE; BEGIN
    IF TG_OP = 'UPDATE' AND NOT NEW.is_active THEN RETURN NEW; END IF; IF TG_OP = 'UPDATE' AND OLD.is_active
       AND NEW.position_id = OLD.position_id AND NEW.permission_id = OLD.permission_id THEN RETURN NEW; END IF;
    SELECT * INTO v_pos FROM worker_institution_positions WHERE id = NEW.position_id;
    IF NOT FOUND OR NOT v_pos.is_active THEN
        RAISE EXCEPTION 'Pozisyon bulunamadı veya aktif değil! position_id: %', NEW.position_id; END IF;
    SELECT * INTO v_perm FROM worker_permission_catalog WHERE id = NEW.permission_id;
    IF NOT FOUND OR NOT v_perm.is_active THEN
        RAISE EXCEPTION 'Yetki katalogda bulunamadı veya aktif değil! permission_id: %', NEW.permission_id; END IF;
    IF v_perm.required_license_type IS NOT NULL AND NOT fn_institution_has_license(v_pos.institution_id,
    v_perm.required_license_type) THEN RAISE EXCEPTION
    'Kurumun bu yetki için gerekli lisansı yok veya geçerli değil! institution_id: %, permission_key: %, lisans türü: %',
            v_pos.institution_id, v_perm.permission_key, v_perm.required_license_type; END IF;
    IF NEW.granted_by_user_id IS NULL THEN IF COALESCE(current_setting('nolbir.system_grant', true), '') <> '1' THEN
        RAISE EXCEPTION 'Yetkiyi veren kullanıcı (granted_by_user_id) zorunludur; sistem atamaları yalnızca varsayılan yetki fonksiyonundan yapılabilir!';
        END IF; RETURN NEW; END IF; IF NOT EXISTS ( SELECT 1 FROM institution_shareholders
        WHERE institution_id = v_pos.institution_id AND user_id = NEW.granted_by_user_id AND is_active AND board_member ) THEN
        RAISE EXCEPTION 'Sadece kurumun aktif yönetim kurulu üyeleri yetki verebilir! user_id: %, institution_id: %',
            NEW.granted_by_user_id, v_pos.institution_id; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- 4) YETKİ SORGULAMA
CREATE OR REPLACE FUNCTION fn_effective_permission_keys(p_user_id INTEGER, p_institution_id INTEGER) RETURNS SMALLINT[] AS $$
    SELECT COALESCE(array_agg(DISTINCT c.permission_key ORDER BY c.permission_key), '{}'::SMALLINT[])
    FROM worker_institution_positions p  JOIN users u ON u.id = p.user_id AND u.is_active
    JOIN institutions i ON i.id = p.institution_id AND i.is_active
    JOIN worker_position_permissions g ON g.position_id = p.id AND g.is_active
    JOIN worker_permission_catalog c ON c.id = g.permission_id AND c.is_active
    WHERE p.user_id = p_user_id AND p.institution_id = p_institution_id AND p.is_active
      AND fn_institution_has_license(p.institution_id, c.required_license_type); $$ LANGUAGE sql STABLE;

CREATE OR REPLACE FUNCTION fn_user_has_permission(p_user_id INTEGER, p_institution_id INTEGER, p_permission_key SMALLINT)
    RETURNS BOOLEAN AS $$ SELECT p_permission_key = ANY (fn_effective_permission_keys(p_user_id, p_institution_id));
    $$ LANGUAGE sql STABLE;

COMMIT;