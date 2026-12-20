-- ============================================================================
-- 125_stock_production_functions.sql
-- Stok hareket senkronu, hammadde stok senkronu, sipariş rezervasyonu,
-- stok lokasyon/şube tutarlılığı, üretim reçetesi ve FEFO partisi.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- STOK SENKRONİZASYON TETİKLEYİCİSİ
CREATE OR REPLACE FUNCTION fn_apply_stock_movement() RETURNS TRIGGER AS $$ DECLARE v_rows INTEGER; BEGIN
    IF NEW.quantity_delta > 0 THEN INSERT INTO listing_branch_stock (institution_id, listing_id, branch_id, lot_no, stock_quantity)
        VALUES (NEW.institution_id, NEW.listing_id, NEW.branch_id, NEW.lot_no, NEW.quantity_delta)
        ON CONFLICT (listing_id, branch_id, (COALESCE(lot_no, '')))
        DO UPDATE SET stock_quantity = listing_branch_stock.stock_quantity + EXCLUDED.stock_quantity,
                      updated_at = CURRENT_TIMESTAMP; ELSE
        UPDATE listing_branch_stock SET stock_quantity = stock_quantity + NEW.quantity_delta,
            updated_at = CURRENT_TIMESTAMP WHERE listing_id = NEW.listing_id AND branch_id = NEW.branch_id
          AND COALESCE(lot_no, '') = COALESCE(NEW.lot_no, '') AND stock_quantity + NEW.quantity_delta >= reserved_quantity;
        GET DIAGNOSTICS v_rows = ROW_COUNT; IF v_rows = 0 THEN
            RAISE EXCEPTION 'Yetersiz stok! listing_id: %, branch_id: %, lot: %, düşülmek istenen: %',
    NEW.listing_id, NEW.branch_id, COALESCE(NEW.lot_no, '-'), -NEW.quantity_delta; END IF; END IF; RETURN NULL; END; $$ LANGUAGE plpgsql;

-- HAMMADDE STOK SENKRONİZASYON TETİKLEYİCİSİ
CREATE OR REPLACE FUNCTION fn_apply_raw_material_movement() RETURNS TRIGGER AS $$ DECLARE
    v_rows INTEGER; BEGIN IF NEW.quantity_delta > 0 THEN
        INSERT INTO raw_material_branch_stock (institution_id, raw_material_id, branch_id, lot_no, expiry_date, stock_quantity)
        VALUES (NEW.institution_id, NEW.raw_material_id, NEW.branch_id, NEW.lot_no, NEW.expiry_date, NEW.quantity_delta)
        ON CONFLICT (raw_material_id, branch_id, (COALESCE(lot_no, '')))
        DO UPDATE SET stock_quantity = raw_material_branch_stock.stock_quantity + EXCLUDED.stock_quantity,
            expiry_date    = COALESCE(raw_material_branch_stock.expiry_date, EXCLUDED.expiry_date),
            updated_at     = CURRENT_TIMESTAMP; ELSE UPDATE raw_material_branch_stock
        SET stock_quantity = stock_quantity + NEW.quantity_delta, updated_at = CURRENT_TIMESTAMP
        WHERE raw_material_id = NEW.raw_material_id AND branch_id = NEW.branch_id
        AND COALESCE(lot_no, '') = COALESCE(NEW.lot_no, '') AND stock_quantity + NEW.quantity_delta >= reserved_quantity;
        GET DIAGNOSTICS v_rows = ROW_COUNT; IF v_rows = 0 THEN
            RAISE EXCEPTION 'Yetersiz hammadde stoğu! raw_material_id: %, branch_id: %, lot: %, düşülmek istenen: %',
                NEW.raw_material_id, NEW.branch_id, COALESCE(NEW.lot_no, '-'), -NEW.quantity_delta; END IF; END IF;
    RETURN NULL; END; $$ LANGUAGE plpgsql;

-- Location-branch tutarlılık trigger'ı
CREATE OR REPLACE FUNCTION fn_check_stock_location_branch() RETURNS TRIGGER AS $$ BEGIN
    IF NEW.location_id IS NOT NULL THEN IF NOT EXISTS ( SELECT 1 FROM stock_locations WHERE id = NEW.location_id
        AND branch_id = NEW.branch_id AND is_active ) THEN RAISE EXCEPTION
        'Stok lokasyonu bu şubeye ait değil veya aktif değil: location=% branch=%', NEW.location_id, NEW.branch_id;
        END IF; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- SİPARİŞ → STOK REZERVASYON TRIGGER'I
CREATE OR REPLACE FUNCTION fn_reserve_stock_on_order_item() RETURNS TRIGGER AS $$ DECLARE v_rows INTEGER; BEGIN
    IF NEW.branch_id IS NULL OR NEW.listing_id IS NULL THEN RETURN NEW; END IF;
    UPDATE listing_branch_stock SET reserved_quantity = reserved_quantity + NEW.quantity, updated_at = CURRENT_TIMESTAMP
        WHERE listing_id = NEW.listing_id AND branch_id = NEW.branch_id AND COALESCE(lot_no, '') = COALESCE(NEW.lot_no, '')
        AND (stock_quantity - reserved_quantity - wip_quantity - qc_hold_quantity - damaged_quantity) >= NEW.quantity;
    GET DIAGNOSTICS v_rows = ROW_COUNT; IF v_rows = 0 THEN RAISE EXCEPTION
        'Sipariş için yetersiz stok: listing=% branch=% lot=% qty=%',
        NEW.listing_id, NEW.branch_id, COALESCE(NEW.lot_no, '-'), NEW.quantity; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- Sipariş iptal → rezervasyon serbest bırakma
CREATE OR REPLACE FUNCTION fn_release_stock_on_order_cancel() RETURNS TRIGGER AS $$ BEGIN
    IF NEW.order_status = 5 AND OLD.order_status <> 5 THEN UPDATE listing_branch_stock lbs
        SET reserved_quantity = GREATEST(reserved_quantity - oi.quantity, 0), updated_at = CURRENT_TIMESTAMP
        FROM order_items oi WHERE oi.order_id = NEW.id AND oi.branch_id IS NOT NULL AND oi.listing_id = lbs.listing_id
        AND oi.branch_id = lbs.branch_id AND COALESCE(oi.lot_no, '') = COALESCE(lbs.lot_no, '');
    END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- STOK DURUM KATMANLARI İÇİN YARDIMCI FONKSİYON
CREATE OR REPLACE FUNCTION fn_lbs_available_quantity(
    p_listing_id UUID, p_branch_id UUID, p_lot_no VARCHAR DEFAULT NULL ) RETURNS INTEGER AS $$
    SELECT COALESCE(SUM(stock_quantity - reserved_quantity - wip_quantity - qc_hold_quantity - damaged_quantity), 0)::INTEGER
    FROM listing_branch_stock WHERE listing_id = p_listing_id AND branch_id = p_branch_id
    AND COALESCE(lot_no, '') = COALESCE(p_lot_no, ''); $$ LANGUAGE sql STABLE;
COMMENT ON FUNCTION fn_lbs_available_quantity IS 'Kullanılabilir stok: stock - reserved - wip - qc_hold - damaged.';

-- production_run_id otomatik bağla (stok hareketi)
CREATE OR REPLACE FUNCTION fn_fill_production_run_id_on_stock_movement() RETURNS TRIGGER AS $$ BEGIN
    IF NEW.reference_type = 17 AND NEW.reference_id IS NOT NULL AND NEW.production_run_id IS NULL THEN
    NEW.production_run_id := NEW.reference_id; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- production_run_id otomatik bağla (hammadde hareketi)
CREATE OR REPLACE FUNCTION fn_fill_production_run_id_on_raw_movement() RETURNS TRIGGER AS $$ BEGIN
    IF NEW.reference_type = 17 AND NEW.reference_id IS NOT NULL AND NEW.production_run_id IS NULL THEN
    NEW.production_run_id := NEW.reference_id; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- production_operations: work_center institution tutarlılık trigger'ı
CREATE OR REPLACE FUNCTION fn_check_work_center_institution() RETURNS TRIGGER AS $$ DECLARE v_run_inst INTEGER;
    v_wc_inst INTEGER; BEGIN IF NEW.work_center_id IS NULL THEN RETURN NEW; END IF;
    SELECT institution_id INTO v_run_inst FROM production_runs WHERE id = NEW.production_run_id;
    SELECT institution_id INTO v_wc_inst FROM work_centers WHERE id = NEW.work_center_id;
    IF v_run_inst IS DISTINCT FROM v_wc_inst THEN RAISE EXCEPTION 'İş merkezi bu kuruma ait değil (run_inst=%, wc_inst=%)',
        v_run_inst, v_wc_inst; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- Sipariş tarihine göre geçerli reçeteyi bul
CREATE OR REPLACE FUNCTION fn_find_active_recipe_for_order( p_listing_id UUID, p_institution_id INTEGER, p_order_date DATE
    ) RETURNS UUID AS $$ SELECT id FROM production_recipes WHERE listing_id = p_listing_id
    AND institution_id = p_institution_id AND is_active = true AND effective_from <= p_order_date
    AND (effective_until IS NULL OR effective_until >= p_order_date) ORDER BY version DESC LIMIT 1; $$ LANGUAGE sql STABLE;

-- FEFO (First Expired First Out) — sıradaki partiyi bul
CREATE OR REPLACE FUNCTION fn_fefo_stock_lot( p_listing_id UUID, p_branch_id UUID, p_quantity INTEGER
    ) RETURNS TABLE(lot_no VARCHAR, expiry_date DATE, available INTEGER, location_id UUID) AS $$
    SELECT lbs.lot_no, lbs.expiry_date,
    (lbs.stock_quantity - lbs.reserved_quantity - lbs.wip_quantity - lbs.qc_hold_quantity - lbs.damaged_quantity)::INTEGER AS
    available, lbs.location_id FROM listing_branch_stock lbs WHERE lbs.listing_id = p_listing_id AND lbs.branch_id = p_branch_id
    AND (lbs.stock_quantity - lbs.reserved_quantity - lbs.wip_quantity - lbs.qc_hold_quantity - lbs.damaged_quantity) > 0
    AND (lbs.expiry_date IS NULL OR lbs.expiry_date >= CURRENT_DATE)
    ORDER BY lbs.expiry_date NULLS LAST, lbs.lot_no NULLS FIRST, lbs.created_at
    LIMIT 1; $$ LANGUAGE sql STABLE;
COMMENT ON FUNCTION fn_fefo_stock_lot IS 'FEFO: son kullanma tarihi en yakın, süresi dolmamış partiyi bul.';

COMMIT;