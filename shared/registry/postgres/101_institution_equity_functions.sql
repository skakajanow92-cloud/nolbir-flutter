-- ============================================================================
-- 101_institution_equity_functions.sql
-- Kurum ortaklık hissesi kontrolü, pay tutarlılığı denetimi,
-- kurum kurucu bootstrap (tek ve çoklu ortak).
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Kurum bazlı toplam ortaklık hissesi %100'ü geçemez
CREATE OR REPLACE FUNCTION fn_check_institution_equity_total() RETURNS TRIGGER AS $$ DECLARE v_total NUMERIC(9,8); BEGIN
    IF NOT NEW.is_active OR NEW.share_percentage IS NULL OR NEW.share_percentage = 0 THEN RETURN NEW; END IF;
    PERFORM 1 FROM institutions WHERE id = NEW.institution_id FOR UPDATE;
    SELECT COALESCE(SUM(share_percentage), 0) INTO v_total FROM institution_shareholders
    WHERE institution_id = NEW.institution_id AND is_active AND id <> COALESCE(NEW.id, -1);
    IF (v_total + NEW.share_percentage) > 1.00000000 THEN RAISE EXCEPTION
        'Kurum ortaklık hisse toplamı %%100 oranını aşamaz! institution_id: %, Mevcut: %%%, Eklenmek istenen: %%%',
            NEW.institution_id, ROUND(v_total * 100, 4),
            ROUND(NEW.share_percentage * 100, 4); END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- PAY TUTARLILIĞI DENETİMİ: aktif ortakları olan her aktif kurumda paylar toplamı tam %100 olmalı
CREATE OR REPLACE FUNCTION fn_audit_institution_equity() RETURNS TABLE (o_institution_id  INTEGER, o_total_share
    NUMERIC, o_active_shareholders BIGINT) AS $$ SELECT s.institution_id, SUM(s.share_percentage), COUNT(*)
    FROM institution_shareholders s JOIN institutions i ON i.id = s.institution_id AND i.is_active
    WHERE s.is_active GROUP BY s.institution_id HAVING SUM(s.share_percentage) <> 1; $$ LANGUAGE sql STABLE;

-- fn_bootstrap_institution_founder_v2
--   Çoklu ortak kabul eder. Eşit veya manuel yüzde dağıtır.
--   Her ortak için sırayla: workers + worker wallet + pozisyon + hisse.
CREATE OR REPLACE FUNCTION fn_bootstrap_institution_founder_v2( p_institution_id INTEGER, p_partners JSONB ) RETURNS VOID AS $$ DECLARE
    c_wallet_type_worker CONSTANT SMALLINT := 2; c_pos_equity_partner CONSTANT SMALLINT := 2;
    c_pos_managing_partner CONSTANT SMALLINT := 3; v_inst RECORD; v_partner_count INTEGER; v_has_share_percentage BOOLEAN;
    v_share_sum NUMERIC(9,8); v_board_count INTEGER; v_managing_count INTEGER; v_elem JSONB; v_user_id INTEGER;
    v_share NUMERIC(9,8); v_position_type SMALLINT; v_board_member BOOLEAN; v_partner_name TEXT; v_worker_id INTEGER;
    v_worker_exists BOOLEAN; v_shareholder_exists BOOLEAN; v_remaining NUMERIC(9,8) := 1.00000000; v_i INTEGER := 0; BEGIN
    SELECT id, currency, country_code, is_active INTO v_inst FROM institutions WHERE id = p_institution_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Kurum bulunamadı: %', p_institution_id; END IF;
    IF NOT v_inst.is_active THEN RAISE EXCEPTION 'Kurum aktif değil: %', p_institution_id; END IF;
    IF p_partners IS NULL OR jsonb_typeof(p_partners) <> 'array' THEN RAISE EXCEPTION 'p_partners bir JSON array olmalı'; END IF;
    v_partner_count := jsonb_array_length(p_partners); IF v_partner_count = 0 THEN
        RAISE EXCEPTION 'En az 1 ortak gerekli (p_partners boş)'; END IF;
    v_has_share_percentage := NULL; v_share_sum := 0; v_board_count := 0; v_managing_count := 0;
    FOR v_elem IN SELECT value FROM jsonb_array_elements(p_partners) LOOP IF v_elem ? 'share_percentage' THEN
            IF v_has_share_percentage IS FALSE THEN RAISE EXCEPTION 'share_percentage ya hepsinde ya hiçbirinde olmalı';
            END IF; v_has_share_percentage := TRUE; v_share_sum := v_share_sum + (v_elem ->> 'share_percentage')::NUMERIC;
        ELSE IF v_has_share_percentage IS TRUE THEN RAISE EXCEPTION 'share_percentage ya hepsinde ya hiçbirinde olmalı';
            END IF; v_has_share_percentage := FALSE; END IF; IF (v_elem ->> 'board_member')::BOOLEAN IS TRUE THEN
            v_board_count := v_board_count + 1; END IF; IF (v_elem ->> 'position_type')::SMALLINT = c_pos_managing_partner THEN
            v_managing_count := v_managing_count + 1; END IF; END LOOP;
    IF v_has_share_percentage THEN IF ABS(v_share_sum - 1.00000000) > 0.00000001 THEN RAISE EXCEPTION
    'Ortaklık payları toplamı %%100 olmalı (şu an: %)', ROUND(v_share_sum * 100, 4); END IF; END IF;
    IF v_board_count = 0 THEN RAISE EXCEPTION 'En az 1 ortak yönetim kurulu üyesi (board_member = true) olmalı';
    END IF; IF v_managing_count = 0 THEN RAISE EXCEPTION 'En az 1 yönetici ortak (position_type = 3) olmalı'; END IF;
    v_i := 0; FOR v_elem IN SELECT value FROM jsonb_array_elements(p_partners) LOOP v_i := v_i + 1;
        v_user_id := (v_elem ->> 'user_id')::INTEGER; IF v_user_id IS NULL THEN
            RAISE EXCEPTION 'Partner #% user_id eksik', v_i; END IF; PERFORM 1 FROM users WHERE id = v_user_id AND is_active;
    IF NOT FOUND THEN RAISE EXCEPTION 'Partner #%: kullanıcı yok veya aktif değil (user_id = %)',
                v_i, v_user_id; END IF;
        v_position_type := COALESCE((v_elem ->> 'position_type')::SMALLINT, c_pos_equity_partner);
    IF v_position_type NOT IN (c_pos_equity_partner, c_pos_managing_partner) THEN
     RAISE EXCEPTION 'Partner #%: geçersiz position_type = % (yalnızca 2 veya 3)', v_i, v_position_type; END IF;
        v_board_member := COALESCE((v_elem ->> 'board_member')::BOOLEAN, TRUE);
        IF v_has_share_percentage THEN v_share := (v_elem ->> 'share_percentage')::NUMERIC;
            IF v_share IS NULL OR v_share <= 0 OR v_share > 1 THEN
                RAISE EXCEPTION 'Partner #%: share_percentage 0 < x <= 1 olmalı (şu an: %)', v_i, v_share; END IF; ELSE
            IF v_i = v_partner_count THEN v_share := v_remaining; ELSE v_share := ROUND(1.00000000 / v_partner_count, 8);
                v_remaining := v_remaining - v_share; END IF; END IF;
        PERFORM 1 FROM institution_shareholders WHERE institution_id = p_institution_id AND user_id = v_user_id AND is_active;
        IF FOUND THEN RAISE EXCEPTION 'Partner #%: kullanıcı zaten bu kurumun aktif ortağı (user_id = %)', v_i, v_user_id; END IF;
        SELECT COALESCE(user_name, LEFT(full_name, 20)) INTO v_partner_name FROM users WHERE id = v_user_id;
        SELECT id INTO v_worker_id FROM workers WHERE user_id = v_user_id; IF v_worker_id IS NULL THEN
            INSERT INTO workers (user_id, worker_name) VALUES (v_user_id, COALESCE(v_partner_name, 'worker'))
            RETURNING id INTO v_worker_id; END IF;
        PERFORM fn_get_or_create_user_wallet( v_user_id, c_wallet_type_worker, v_inst.currency );
        INSERT INTO worker_institution_positions ( user_id, institution_id, position_type, is_active
            ) VALUES (v_user_id, p_institution_id, v_position_type, TRUE)
            ON CONFLICT (user_id, institution_id) WHERE is_active = TRUE DO NOTHING;
        INSERT INTO institution_shareholders ( institution_id, user_id, share_percentage, partner_type, board_member, is_active
        ) VALUES (p_institution_id, v_user_id, v_share, v_position_type, v_board_member, TRUE)
        ON CONFLICT (institution_id, user_id) WHERE is_active DO NOTHING;  END LOOP;
    UPDATE institutions SET is_verified = TRUE, verified_by_user_id = (SELECT user_id FROM institution_shareholders
        WHERE institution_id = p_institution_id AND is_active ORDER BY share_percentage DESC, id LIMIT 1)
        WHERE id = p_institution_id AND is_verified = FALSE; END; $$ LANGUAGE plpgsql;
COMMENT ON FUNCTION fn_bootstrap_institution_founder_v2 IS
 'Çoklu ortak ile kurum başlangıcı. Her ortak için workers + worker wallet (type 2) + pozisyon + hisse açar. Trigger üzerinden yetkileri verir. Hata durumunda exception fırlatır.';

-- Uyumluluk: eski imza korunur, tek ortakla v2'yi çağırır
CREATE OR REPLACE FUNCTION fn_bootstrap_institution_founder( p_institution_id INTEGER, p_founder_user_id INTEGER)
    RETURNS VOID AS $$ DECLARE v_partners JSONB; BEGIN v_partners := jsonb_build_array( jsonb_build_object( 'user_id',
    p_founder_user_id, 'share_percentage', 1.00000000, 'position_type', 3, 'board_member', TRUE ) );
    PERFORM fn_bootstrap_institution_founder_v2(p_institution_id, v_partners); END; $$ LANGUAGE plpgsql;
COMMENT ON FUNCTION fn_bootstrap_institution_founder IS
 'Geriye dönük uyumluluk için: tek ortağı %100 hisse ile bootstrap eder. Yeni kod fn_bootstrap_institution_founder_v2 kullanmalı.';

COMMIT;