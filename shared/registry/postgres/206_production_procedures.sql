-- ============================================================================
-- 206_production_procedures.sql
-- Üretim partisi tamamlama (FEFO tüketim + bitmiş ürün girişi).
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

CREATE OR REPLACE PROCEDURE sp_complete_production_run( p_run_id UUID, p_actual_output_quantity NUMERIC(18, 4),
    p_consumption_overrides JSONB DEFAULT NULL,
    p_performed_by_user_id INTEGER DEFAULT NULL, p_waste_quantity NUMERIC(18, 4) DEFAULT 0) LANGUAGE plpgsql AS $$ DECLARE
    c_run_planned         CONSTANT SMALLINT := 0;
    c_run_in_progress     CONSTANT SMALLINT := 1; c_run_completed       CONSTANT SMALLINT := 2;
    c_rmm_prod_consumption CONSTANT SMALLINT := 1;
    c_sm_stock_in         CONSTANT SMALLINT := 0;
    c_ref_production_run  CONSTANT SMALLINT := 17;
    v_run production_runs%ROWTYPE; v_recipe production_recipes%ROWTYPE; r_comp RECORD; r_lot RECORD; v_key TEXT;
    v_ratio NUMERIC; v_planned NUMERIC(18, 4); v_actual NUMERIC(18, 4); v_remaining NUMERIC(18, 4); v_take NUMERIC(18, 4); BEGIN
    SELECT * INTO v_run FROM production_runs WHERE id = p_run_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Üretim partisi bulunamadı! run_id: %', p_run_id; END IF;
    IF v_run.production_run_status NOT IN (c_run_planned, c_run_in_progress) THEN
        RAISE EXCEPTION 'Bu üretim partisi zaten sonuçlanmış (production_run_status: %)!', v_run.production_run_status; END IF;
    IF p_actual_output_quantity IS NULL OR p_actual_output_quantity <= 0 THEN
        RAISE EXCEPTION 'Gerçekleşen üretim miktarı sıfırdan büyük olmalıdır!'; END IF;
    IF p_actual_output_quantity <> trunc(p_actual_output_quantity) THEN
        RAISE EXCEPTION 'Bitmiş ürün stoğu tam sayı tutuluyor; kesirli üretim miktarı kabul edilmez! (%)',
        p_actual_output_quantity; END IF; IF p_waste_quantity IS NULL OR p_waste_quantity < 0 THEN
        RAISE EXCEPTION 'Fire miktarı negatif olamaz!'; END IF;
    IF p_performed_by_user_id IS NOT NULL THEN IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_performed_by_user_id AND is_active)
           OR NOT fn_is_user_affiliated_with_institution(p_performed_by_user_id, v_run.institution_id) THEN
           RAISE EXCEPTION 'İşlemi yapan kullanıcı bulunamadı, aktif değil veya kuruma bağlı değil: %',
           p_performed_by_user_id; END IF; END IF;
    SELECT * INTO v_recipe FROM production_recipes WHERE id = v_run.recipe_id AND institution_id = v_run.institution_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Reçete bulunamadı! recipe_id: %', v_run.recipe_id; END IF;
    IF p_consumption_overrides IS NOT NULL THEN IF jsonb_typeof(p_consumption_overrides) <> 'object' THEN
            RAISE EXCEPTION 'Tüketim override''ları bir JSON nesnesi olmalıdır!'; END IF;
        FOR v_key IN SELECT jsonb_object_keys(p_consumption_overrides) LOOP
            IF NOT EXISTS (SELECT 1 FROM production_recipe_components WHERE recipe_id = v_run.recipe_id
        AND raw_material_id::text = v_key) THEN RAISE EXCEPTION 'Override anahtarı reçetede olmayan bir hammadde: %', v_key; END IF;
            IF jsonb_typeof(p_consumption_overrides -> v_key) <> 'number'
               OR (p_consumption_overrides ->> v_key)::NUMERIC < 0 THEN
               RAISE EXCEPTION 'Override değeri negatif olmayan bir sayı olmalıdır (hammadde: %)', v_key; END IF; END LOOP; END IF;
    v_ratio := p_actual_output_quantity / v_recipe.output_quantity; FOR r_comp IN
        SELECT * FROM production_recipe_components WHERE recipe_id = v_run.recipe_id ORDER BY raw_material_id LOOP
        v_planned := ROUND(r_comp.quantity_per_batch * v_ratio, 4);
        v_actual  := COALESCE((p_consumption_overrides ->> r_comp.raw_material_id::text)::NUMERIC(18, 4), v_planned);
        v_remaining := v_actual; IF v_remaining > 0 THEN FOR r_lot IN
                SELECT lot_no, stock_quantity - reserved_quantity AS available FROM raw_material_branch_stock
                WHERE raw_material_id = r_comp.raw_material_id AND branch_id = v_run.branch_id
                  AND stock_quantity - reserved_quantity > 0 AND (expiry_date IS NULL OR expiry_date >= CURRENT_DATE)
                ORDER BY expiry_date NULLS LAST, lot_no NULLS FIRST FOR UPDATE LOOP
                v_take := LEAST(v_remaining, r_lot.available); INSERT INTO raw_material_movements (
                    institution_id, raw_material_id, branch_id, lot_no, movement_type, quantity_delta,
                    reference_type, reference_id, performed_by_user_id) VALUES (
                    v_run.institution_id, r_comp.raw_material_id, v_run.branch_id, r_lot.lot_no,
                    c_rmm_prod_consumption, -v_take, c_ref_production_run, p_run_id, p_performed_by_user_id);
                v_remaining := v_remaining - v_take; EXIT WHEN v_remaining <= 0; END LOOP; IF v_remaining > 0 THEN
                RAISE EXCEPTION 'Yetersiz hammadde stoğu (süresi geçmemiş, rezerve olmayan)! raw_material_id: %, gereken: %, eksik: %',
                    r_comp.raw_material_id, v_actual, v_remaining; END IF; END IF; INSERT INTO production_run_consumptions (
            institution_id, production_run_id, raw_material_id, planned_quantity, actual_quantity_consumed)
        VALUES (v_run.institution_id, p_run_id, r_comp.raw_material_id, v_planned, v_actual); END LOOP;
    INSERT INTO stock_movements ( institution_id, listing_id, branch_id, lot_no, movement_type, quantity_delta,
        reference_type, reference_id, performed_by_user_id, notes) VALUES (
        v_run.institution_id, v_recipe.listing_id, v_run.branch_id, v_run.batch_number,
        c_sm_stock_in, p_actual_output_quantity::INTEGER,
        c_ref_production_run, p_run_id, p_performed_by_user_id, 'Üretim partisi: ' || v_run.batch_number); UPDATE production_runs
    SET production_run_status = c_run_completed, actual_output_quantity = p_actual_output_quantity, waste_quantity = p_waste_quantity,
        actual_end = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP WHERE id = p_run_id; END; $$;

COMMIT;