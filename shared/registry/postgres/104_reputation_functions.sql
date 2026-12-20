-- ============================================================================
-- 104_reputation_functions.sql
-- İtibar skoru hesaplama, senkronizasyon ve kurum ayrıcalık değerlendirme.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Tek bir hedefin (kullanıcı / çalışan / kurum) kategori bazlı itibar özetini onaylı puanlardan yeniden hesaplar
CREATE OR REPLACE FUNCTION fn_recalc_reputation( p_target_type SMALLINT,  p_user_id INTEGER, p_institution_id INTEGER,
    p_category_code SMALLINT ) RETURNS VOID AS $$ DECLARE v_avg   DECIMAL(3, 2); v_count INTEGER; BEGIN
    IF p_category_code IS NULL OR p_category_code % 100 = 0 THEN RAISE EXCEPTION 'Geçersiz kategori yaprağı: %', p_category_code; END IF;
    IF (p_target_type IN (0, 1) AND p_user_id IS NULL) OR (p_target_type = 2 AND p_institution_id IS NULL)
       OR p_target_type NOT IN (0, 1, 2) THEN RAISE EXCEPTION 'Tutarsız değerlendirme hedefi: target_type=%, user_id=%, institution_id=%',
            p_target_type, p_user_id, p_institution_id; END IF;
    PERFORM pg_advisory_xact_lock(hashtext( 'rep:' || p_target_type || ':' || COALESCE(p_user_id, p_institution_id) || ':' || p_category_code));
    IF p_target_type = 2 THEN SELECT ROUND(AVG(score), 2), COUNT(*) INTO v_avg, v_count FROM ratings
        WHERE target_institution_id = p_institution_id AND target_type = 2 AND category_code = p_category_code AND rating_status = 1;
        IF v_count = 0 THEN UPDATE institution_domain_reputations
            SET total_rating_count = 0, average_score = 5.00, updated_at = CURRENT_TIMESTAMP
            WHERE institution_id = p_institution_id AND category_code = p_category_code; ELSE
            INSERT INTO institution_domain_reputations (institution_id, category_code, total_rating_count, average_score, updated_at)
            VALUES (p_institution_id, p_category_code, v_count, v_avg, CURRENT_TIMESTAMP)
            ON CONFLICT (institution_id, category_code) DO UPDATE SET total_rating_count = EXCLUDED.total_rating_count,
                average_score = EXCLUDED.average_score, updated_at = CURRENT_TIMESTAMP; END IF; ELSIF p_target_type = 1 THEN
        SELECT ROUND(AVG(score), 2), COUNT(*) INTO v_avg, v_count FROM ratings WHERE target_user_id = p_user_id AND target_type = 1
          AND category_code = p_category_code AND rating_status = 1; IF v_count = 0 THEN
            UPDATE worker_domain_reputations SET total_rating_count = 0, average_score = 5.00, updated_at = CURRENT_TIMESTAMP
            WHERE user_id = p_user_id AND category_code = p_category_code; ELSE
            INSERT INTO worker_domain_reputations (user_id, category_code, total_rating_count, average_score, updated_at)
            VALUES (p_user_id, p_category_code, v_count, v_avg, CURRENT_TIMESTAMP)
            ON CONFLICT (user_id, category_code) DO UPDATE SET total_rating_count = EXCLUDED.total_rating_count,
                average_score = EXCLUDED.average_score, updated_at = CURRENT_TIMESTAMP; END IF; ELSE
        SELECT ROUND(AVG(score), 2), COUNT(*) INTO v_avg, v_count FROM ratings
        WHERE target_user_id = p_user_id AND target_type = 0 AND category_code = p_category_code AND rating_status = 1;
        IF v_count = 0 THEN UPDATE user_domain_reputations
            SET total_rating_count = 0, average_score = 5.00, updated_at = CURRENT_TIMESTAMP
            WHERE user_id = p_user_id AND category_code = p_category_code; ELSE
            INSERT INTO user_domain_reputations (user_id, category_code, total_rating_count, average_score, updated_at)
            VALUES (p_user_id, p_category_code, v_count, v_avg, CURRENT_TIMESTAMP)
            ON CONFLICT (user_id, category_code) DO UPDATE SET total_rating_count = EXCLUDED.total_rating_count,
                average_score = EXCLUDED.average_score, updated_at = CURRENT_TIMESTAMP; END IF; END IF; END; $$ LANGUAGE plpgsql;

-- Trigger: yeni / değişen değerlendirme sonrası etkilenen hedefleri yeniden hesaplar
CREATE OR REPLACE FUNCTION fn_sync_reputation_scores() RETURNS TRIGGER AS $$ BEGIN IF TG_OP = 'INSERT' THEN
    IF NEW.rating_status = 1 THEN PERFORM fn_recalc_reputation(NEW.target_type, NEW.target_user_id, NEW.target_institution_id,
        NEW.category_code); END IF; ELSIF TG_OP = 'UPDATE' THEN
        IF OLD.rating_status = 1 OR NEW.rating_status = 1 THEN
            PERFORM fn_recalc_reputation(NEW.target_type, NEW.target_user_id, NEW.target_institution_id, NEW.category_code);
            IF (OLD.target_type, OLD.target_user_id, OLD.target_institution_id, OLD.category_code) IS DISTINCT FROM
               (NEW.target_type, NEW.target_user_id, NEW.target_institution_id, NEW.category_code) THEN
                PERFORM fn_recalc_reputation(OLD.target_type, OLD.target_user_id, OLD.target_institution_id, OLD.category_code);
            END IF; END IF; END IF; RETURN NULL; END; $$ LANGUAGE plpgsql;

-- 2) NESNEL AYRICALIK MOTORU
CREATE OR REPLACE FUNCTION fn_evaluate_institution_privilege( p_institution_id INTEGER, p_category_code  SMALLINT)
    RETURNS VOID AS $$ DECLARE
    c_basis_average CONSTANT SMALLINT := 0;  c_basis_compliance CONSTANT SMALLINT := 2;
    v_inst_active BOOLEAN; r_tier RECORD; v_cat_cnt INTEGER;  v_cat_avg  NUMERIC;  v_cat_comp  NUMERIC;
    v_agg_cnt BIGINT; v_agg_avg  NUMERIC; v_agg_comp  NUMERIC; v_cnt BIGINT; v_value NUMERIC; v_qualifies BOOLEAN; BEGIN
    SELECT is_active INTO v_inst_active FROM institutions WHERE id = p_institution_id; IF NOT FOUND THEN RETURN; END IF;
    SELECT total_rating_count, average_score, compliance_score INTO v_cat_cnt, v_cat_avg, v_cat_comp
    FROM institution_domain_reputations WHERE institution_id = p_institution_id AND category_code = p_category_code;
    SELECT COALESCE(SUM(total_rating_count), 0), CASE WHEN SUM(total_rating_count) > 0
        THEN SUM(average_score * total_rating_count) / SUM(total_rating_count) END, MIN(compliance_score)
    INTO v_agg_cnt, v_agg_avg, v_agg_comp FROM institution_domain_reputations WHERE institution_id = p_institution_id;
    FOR r_tier IN SELECT * FROM institution_privilege_tiers WHERE is_active AND (category_code IS NULL
        OR category_code = p_category_code) ORDER BY id LOOP IF r_tier.category_code IS NULL THEN v_cnt := v_agg_cnt;
            v_value := CASE r_tier.basis WHEN c_basis_average THEN v_agg_avg END; ELSE
            v_cnt := COALESCE(v_cat_cnt, 0); v_value := CASE r_tier.basis WHEN c_basis_average THEN v_cat_avg  WHEN c_basis_compliance THEN v_cat_comp END;
        END IF; v_qualifies := v_inst_active AND v_value IS NOT NULL AND v_value >= r_tier.min_threshold
            AND v_cnt >= r_tier.min_rating_count AND (r_tier.basis <> c_basis_average OR v_cnt > 0); IF v_qualifies THEN
            INSERT INTO institution_privilege_grants (institution_id, tier_id, achieved_score, achieved_rating_count)
            VALUES (p_institution_id, r_tier.id, ROUND(v_value, 2), v_cnt) ON CONFLICT (institution_id, tier_id)
            WHERE is_current DO NOTHING; ELSE UPDATE institution_privilege_grants SET is_current = false,
            revoked_at = CURRENT_TIMESTAMP WHERE institution_id = p_institution_id AND tier_id = r_tier.id
            AND is_current; END IF; END LOOP; END; $$ LANGUAGE plpgsql;

-- institution_domain_reputations değişince (fn_recalc_reputation zincirinin sonraki halkası)
CREATE OR REPLACE FUNCTION fn_trg_evaluate_institution_privilege() RETURNS TRIGGER AS $$ BEGIN
    PERFORM fn_evaluate_institution_privilege(NEW.institution_id, NEW.category_code);
    RETURN NULL; END; $$ LANGUAGE plpgsql;

-- Grant kayıtları kanıt defteridir: silinemez, tek izin verilen değişiklik otomatik geri alma
CREATE OR REPLACE FUNCTION fn_guard_privilege_grant_change() RETURNS TRIGGER AS $$ BEGIN
    IF TG_OP = 'UPDATE' AND OLD.is_current AND NOT NEW.is_current AND NEW.revoked_at IS NOT NULL
        AND (to_jsonb(NEW) - 'is_current' - 'revoked_at') = (to_jsonb(OLD) - 'is_current' - 'revoked_at') THEN
        RETURN NEW; END IF; RAISE EXCEPTION
    'Ayrıcalık kayıtları değiştirilemez veya silinemez; yalnızca otomatik geri alma yapılabilir! id: %',
    OLD.id; END; $$ LANGUAGE plpgsql;

COMMIT;