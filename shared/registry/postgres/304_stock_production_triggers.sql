-- ============================================================================
-- 304_stock_production_triggers.sql
-- Stok hareket senkronu, sipariş rezervasyonu, üretim ve departman
-- tutarlılık iş kuralı trigger'ları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Stok hareket senkronu
DROP TRIGGER IF EXISTS trg_apply_stock_movement ON stock_movements;
CREATE TRIGGER trg_apply_stock_movement AFTER INSERT ON stock_movements
FOR EACH ROW EXECUTE FUNCTION fn_apply_stock_movement();

-- Hammadde hareket senkronu
DROP TRIGGER IF EXISTS trg_apply_raw_material_movement ON raw_material_movements;
CREATE TRIGGER trg_apply_raw_material_movement AFTER INSERT ON raw_material_movements
FOR EACH ROW EXECUTE FUNCTION fn_apply_raw_material_movement();

-- Stok lokasyon-şube tutarlılığı
DROP TRIGGER IF EXISTS trg_check_stock_location_branch ON listing_branch_stock;
CREATE TRIGGER trg_check_stock_location_branch BEFORE INSERT OR UPDATE OF location_id, branch_id ON listing_branch_stock
FOR EACH ROW EXECUTE FUNCTION fn_check_stock_location_branch();

-- Sipariş → stok rezervasyonu
DROP TRIGGER IF EXISTS trg_reserve_stock_on_order_item ON order_items;
CREATE TRIGGER trg_reserve_stock_on_order_item AFTER INSERT ON order_items
FOR EACH ROW EXECUTE FUNCTION fn_reserve_stock_on_order_item();

-- Sipariş iptal → rezervasyon serbest bırakma
DROP TRIGGER IF EXISTS trg_release_stock_on_order_cancel ON marketplace_orders;
CREATE TRIGGER trg_release_stock_on_order_cancel AFTER UPDATE OF order_status ON marketplace_orders
FOR EACH ROW WHEN (NEW.order_status = 5 AND OLD.order_status <> 5)
EXECUTE FUNCTION fn_release_stock_on_order_cancel();

-- Üretim partisi ID otomatik bağlama (stok hareketi)
DROP TRIGGER IF EXISTS trg_fill_prod_run_stock_movement ON stock_movements;
CREATE TRIGGER trg_fill_prod_run_stock_movement BEFORE INSERT ON stock_movements
FOR EACH ROW EXECUTE FUNCTION fn_fill_production_run_id_on_stock_movement();

-- Üretim partisi ID otomatik bağlama (hammadde hareketi)
DROP TRIGGER IF EXISTS trg_fill_prod_run_raw_movement ON raw_material_movements;
CREATE TRIGGER trg_fill_prod_run_raw_movement BEFORE INSERT ON raw_material_movements
FOR EACH ROW EXECUTE FUNCTION fn_fill_production_run_id_on_raw_movement();

-- İş merkezi kurum tutarlılığı
DROP TRIGGER IF EXISTS trg_check_work_center_institution ON production_operations;
CREATE TRIGGER trg_check_work_center_institution
BEFORE INSERT OR UPDATE OF work_center_id, production_run_id ON production_operations
FOR EACH ROW EXECUTE FUNCTION fn_check_work_center_institution();

-- Departman-şube tutarlılığı
DROP TRIGGER IF EXISTS trg_check_position_department_consistency ON worker_institution_positions;
CREATE TRIGGER trg_check_position_department_consistency BEFORE INSERT OR UPDATE OF department_id, branch_id, institution_id
ON worker_institution_positions FOR EACH ROW EXECUTE FUNCTION fn_check_position_department_consistency();

-- Departman yöneticisi tutarlılığı
DROP TRIGGER IF EXISTS trg_check_department_manager ON institution_departments;
CREATE TRIGGER trg_check_department_manager BEFORE INSERT OR UPDATE OF manager_user_id, institution_id
ON institution_departments FOR EACH ROW EXECUTE FUNCTION fn_check_department_manager();

COMMIT;