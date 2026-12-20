-- ============================================================================
-- 029_production.sql
-- Üretim: iş merkezleri, hammadde, reçeteler, planlama, partiler,
-- operasyonlar, tüketim, hammadde hareketleri.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- İŞ MERKEZLERİ (work centers)
CREATE TABLE IF NOT EXISTS work_centers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    branch_id UUID REFERENCES institution_branches(id) ON DELETE RESTRICT,
    work_center_code VARCHAR(30) NOT NULL,
    work_center_name VARCHAR(150) NOT NULL,
    work_center_type SMALLINT NOT NULL DEFAULT 0,
    cost_rate_per_hour DECIMAL(18, 8) CHECK (cost_rate_per_hour IS NULL OR cost_rate_per_hour >= 0),
    parallel_stations INTEGER NOT NULL DEFAULT 1 CHECK (parallel_stations > 0),
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_work_center_code UNIQUE (institution_id, work_center_code),
    CONSTRAINT uq_work_center_id_inst UNIQUE (id, institution_id),
    CONSTRAINT chk_wc_type CHECK (work_center_type BETWEEN 0 AND 3));
CREATE INDEX IF NOT EXISTS idx_wc_institution ON work_centers(institution_id, is_active);
CREATE INDEX IF NOT EXISTS idx_wc_branch ON work_centers(branch_id, is_active) WHERE branch_id IS NOT NULL;
COMMENT ON TABLE work_centers IS 'Üretim iş merkezleri (makine, manuel istasyon, montaj hattı, fason).';
COMMENT ON COLUMN work_centers.work_center_type IS '0=MACHINE, 1=MANUAL, 2=LINE, 3=SUBCONTRACTOR';

-- Hammade tanimlamalari
CREATE TABLE IF NOT EXISTS raw_materials (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    material_code VARCHAR(50) NOT NULL,
    material_name VARCHAR(150) NOT NULL,
    unit_type SMALLINT NOT NULL DEFAULT 0,
    default_supplier_institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    min_stock_alert_qty DECIMAL(18, 4) NOT NULL DEFAULT 0.00 CHECK (min_stock_alert_qty >= 0),
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT unq_institution_material_code UNIQUE (institution_id, material_code),
    CONSTRAINT uq_rawmat_id_institution UNIQUE (id, institution_id) );
CREATE INDEX IF NOT EXISTS idx_raw_materials_institution ON raw_materials(institution_id);

-- Hammade stoklari (sube/lot bazli)
CREATE TABLE IF NOT EXISTS raw_material_branch_stock (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    raw_material_id UUID NOT NULL,
    branch_id UUID NOT NULL,
    lot_no VARCHAR(50),
    expiry_date DATE,
    stock_quantity DECIMAL(18, 4) NOT NULL DEFAULT 0.00 CHECK (stock_quantity >= 0),
    reserved_quantity DECIMAL(18, 4) NOT NULL DEFAULT 0.00 CHECK (reserved_quantity >= 0),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_rmbs_material FOREIGN KEY (raw_material_id, institution_id)
        REFERENCES raw_materials (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_rmbs_branch FOREIGN KEY (branch_id, institution_id)
        REFERENCES institution_branches (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_raw_reserved_lte_stock CHECK (reserved_quantity <= stock_quantity) );
CREATE UNIQUE INDEX IF NOT EXISTS uq_rmbs ON raw_material_branch_stock (raw_material_id, branch_id, (COALESCE(lot_no, '')));
CREATE INDEX IF NOT EXISTS idx_rmbs_branch ON raw_material_branch_stock(branch_id);

-- Recete bilgileri
CREATE TABLE IF NOT EXISTS production_recipes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    listing_id UUID NOT NULL,
    recipe_name VARCHAR(150) NOT NULL,
    version INTEGER NOT NULL DEFAULT 1,
    output_quantity DECIMAL(18, 4) NOT NULL CHECK (output_quantity > 0),
    output_unit_type SMALLINT NOT NULL DEFAULT 0,
    is_active BOOLEAN NOT NULL DEFAULT true,
    effective_from DATE NOT NULL DEFAULT CURRENT_DATE,
    effective_until DATE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_recipe_dates CHECK (effective_until IS NULL OR effective_until >= effective_from),
    CONSTRAINT fk_recipe_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT unq_recipe_listing_version UNIQUE (listing_id, version),
    CONSTRAINT uq_recipe_id_institution UNIQUE (id, institution_id) );
CREATE INDEX IF NOT EXISTS idx_recipes_institution ON production_recipes(institution_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_active_recipe_per_listing ON production_recipes (listing_id) WHERE is_active = true;
CREATE INDEX IF NOT EXISTS idx_recipes_effective
    ON production_recipes(listing_id, effective_from DESC, effective_until DESC);
COMMENT ON COLUMN production_recipes.effective_from IS 'Bu reçete versiyonunun geçerlilik başlangıcı.';
COMMENT ON COLUMN production_recipes.effective_until IS'Bu reçete versiyonunun geçerlilik bitişi (NULL = süresiz).';

CREATE TABLE IF NOT EXISTS production_recipe_components (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    recipe_id UUID NOT NULL,
    raw_material_id UUID NOT NULL,
    quantity_per_batch DECIMAL(18, 4) NOT NULL CHECK (quantity_per_batch > 0),
    notes TEXT,
    CONSTRAINT fk_prc_recipe FOREIGN KEY (recipe_id, institution_id)
        REFERENCES production_recipes (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_prc_material FOREIGN KEY (raw_material_id, institution_id)
        REFERENCES raw_materials (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT unq_recipe_component UNIQUE (recipe_id, raw_material_id) );

-- Uretim planlama
CREATE TABLE IF NOT EXISTS production_schedules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    recipe_id UUID NOT NULL,
    branch_id UUID NOT NULL,
    cadence SMALLINT NOT NULL DEFAULT 0,
    planned_quantity_per_cycle DECIMAL(18, 4) NOT NULL CHECK (planned_quantity_per_cycle > 0),
    is_active BOOLEAN NOT NULL DEFAULT true,
    next_run_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_psched_recipe FOREIGN KEY (recipe_id, institution_id)
        REFERENCES production_recipes (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_psched_branch FOREIGN KEY (branch_id, institution_id)
        REFERENCES institution_branches (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT uq_psched_id_institution UNIQUE (id, institution_id) );
CREATE INDEX IF NOT EXISTS idx_prod_schedules_recipe ON production_schedules(recipe_id);
CREATE INDEX IF NOT EXISTS idx_prod_schedules_branch ON production_schedules(branch_id);
CREATE INDEX IF NOT EXISTS idx_prod_schedules_due ON production_schedules(next_run_at) WHERE is_active = true;

-- Fiili uretim partileri
CREATE TABLE IF NOT EXISTS production_runs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    schedule_id UUID,
    recipe_id UUID NOT NULL,
    branch_id UUID NOT NULL,
    batch_number VARCHAR(50) NOT NULL,
    cadence SMALLINT NOT NULL DEFAULT 0,
    planned_output_quantity DECIMAL(18, 4) NOT NULL CHECK (planned_output_quantity > 0),
    actual_output_quantity DECIMAL(18, 4) CHECK (actual_output_quantity IS NULL OR actual_output_quantity >= 0),
    waste_quantity DECIMAL(18, 4) NOT NULL DEFAULT 0.00 CHECK (waste_quantity >= 0),
    production_run_status SMALLINT NOT NULL DEFAULT 0,
    supervised_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    scheduled_start TIMESTAMP WITH TIME ZONE,
    order_item_id UUID REFERENCES order_items(id) ON DELETE RESTRICT,
    production_type SMALLINT NOT NULL DEFAULT 0,
    actual_start TIMESTAMP WITH TIME ZONE,
    actual_end TIMESTAMP WITH TIME ZONE,
    notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_prun_schedule FOREIGN KEY (schedule_id, institution_id)
        REFERENCES production_schedules (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_prun_recipe FOREIGN KEY (recipe_id, institution_id)
        REFERENCES production_recipes (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_prun_branch FOREIGN KEY (branch_id, institution_id)
        REFERENCES institution_branches (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT unq_recipe_batch_number UNIQUE (recipe_id, batch_number),
    CONSTRAINT uq_prun_id_institution UNIQUE (id, institution_id),
    CONSTRAINT chk_prod_run_type CHECK (production_type BETWEEN 0 AND 2),
    CONSTRAINT chk_prod_run_mto_order CHECK (production_type <> 1 OR order_item_id IS NOT NULL),
    CONSTRAINT chk_production_run_dates CHECK (actual_end IS NULL OR actual_start IS NULL OR actual_end >= actual_start) );
CREATE INDEX IF NOT EXISTS idx_production_runs_recipe ON production_runs(recipe_id);
CREATE INDEX IF NOT EXISTS idx_production_runs_branch_status ON production_runs(branch_id, production_run_status);
CREATE INDEX IF NOT EXISTS idx_production_runs_schedule ON production_runs(schedule_id) WHERE schedule_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_prod_runs_order_item ON production_runs(order_item_id) WHERE order_item_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_prod_runs_type ON production_runs(institution_id, production_type, production_run_status);

-- URETİM OPERASYONLARI
CREATE TABLE IF NOT EXISTS production_operations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    production_run_id UUID NOT NULL REFERENCES production_runs(id) ON DELETE RESTRICT,
    operation_sequence SMALLINT NOT NULL CHECK (operation_sequence > 0),
    operation_name VARCHAR(100) NOT NULL,
    work_center_id UUID REFERENCES work_centers(id) ON DELETE RESTRICT,
    planned_start TIMESTAMP WITH TIME ZONE,
    planned_end TIMESTAMP WITH TIME ZONE,
    actual_start TIMESTAMP WITH TIME ZONE,
    actual_end TIMESTAMP WITH TIME ZONE,
    operation_status SMALLINT NOT NULL DEFAULT 0,
    qty_good INTEGER NOT NULL DEFAULT 0 CHECK (qty_good >= 0),
    qty_scrap INTEGER NOT NULL DEFAULT 0 CHECK (qty_scrap >= 0),
    notes TEXT,
    performed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_prod_op_seq UNIQUE (production_run_id, operation_sequence),
    CONSTRAINT chk_prod_op_status CHECK (operation_status BETWEEN 0 AND 4),
    CONSTRAINT chk_prod_op_dates CHECK ( (planned_end IS NULL OR planned_start IS NULL OR planned_end >= planned_start)
        AND (actual_end IS NULL OR actual_start IS NULL OR actual_end >= actual_start) ) );
CREATE INDEX IF NOT EXISTS idx_prod_ops_run ON production_operations(production_run_id, operation_sequence);
CREATE INDEX IF NOT EXISTS idx_prod_ops_work_center ON production_operations(work_center_id, operation_status) WHERE work_center_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_prod_ops_status ON production_operations(operation_status);
COMMENT ON TABLE production_operations IS 'Üretim partisi operasyon adımları. Sıra operation_sequence ile.';
COMMENT ON COLUMN production_operations.operation_status IS '0=PENDING, 1=IN_PROGRESS, 2=DONE, 3=SKIPPED, 4=CANCELLED';

-- Uretim tuketim farklari
CREATE TABLE IF NOT EXISTS production_run_consumptions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    production_run_id UUID NOT NULL,
    raw_material_id UUID NOT NULL,
    planned_quantity DECIMAL(18, 4) NOT NULL CHECK (planned_quantity >= 0),
    actual_quantity_consumed DECIMAL(18, 4) NOT NULL CHECK (actual_quantity_consumed >= 0),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_prcons_run FOREIGN KEY (production_run_id, institution_id)
        REFERENCES production_runs (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_prcons_material FOREIGN KEY (raw_material_id, institution_id)
        REFERENCES raw_materials (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT unq_run_consumption_material UNIQUE (production_run_id, raw_material_id) );
CREATE INDEX IF NOT EXISTS idx_run_consumptions_run ON production_run_consumptions(production_run_id);

-- Hammade hareketlerinin muhasebe defteri
CREATE TABLE IF NOT EXISTS raw_material_movements (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    raw_material_id UUID NOT NULL,
    branch_id UUID NOT NULL,
    lot_no VARCHAR(50),
    movement_type SMALLINT NOT NULL,
    quantity_delta DECIMAL(18, 4) NOT NULL CHECK (quantity_delta <> 0),
    reference_type SMALLINT,
    reference_id UUID,
    performed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    production_run_id UUID REFERENCES production_runs(id) ON DELETE RESTRICT,
    notes TEXT,
    expiry_date DATE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_rmm_material FOREIGN KEY (raw_material_id, institution_id)
        REFERENCES raw_materials (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_rmm_branch FOREIGN KEY (branch_id, institution_id)
        REFERENCES institution_branches (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_rmm_reference_pair CHECK ((reference_type IS NULL) = (reference_id IS NULL)),
    CONSTRAINT chk_raw_movement_delta_sign CHECK (
        (movement_type IN (0, 2) AND quantity_delta > 0) OR
        (movement_type IN (1, 4, 5) AND quantity_delta < 0) OR
        (movement_type = 3) ) );
CREATE INDEX IF NOT EXISTS idx_raw_movements_material_branch ON raw_material_movements(raw_material_id, branch_id);
CREATE INDEX IF NOT EXISTS idx_raw_movements_reference ON raw_material_movements(reference_type, reference_id);
CREATE INDEX IF NOT EXISTS idx_rmm_production_run ON raw_material_movements(production_run_id) WHERE production_run_id IS NOT NULL;
COMMENT ON COLUMN raw_material_movements.production_run_id IS
    'Bu hareket bir üretim partisinden geldiyse ilgili production_runs.id.';

COMMIT;