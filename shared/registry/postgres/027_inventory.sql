-- ============================================================================
-- 027_inventory.sql
-- Stok lokasyonları, şube stoku, stok hareketleri, sayım, transfer,
-- rezervasyon.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- STOK LOKASYONLARI
CREATE TABLE IF NOT EXISTS stock_locations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    branch_id UUID NOT NULL REFERENCES institution_branches(id) ON DELETE RESTRICT,
    parent_location_id UUID REFERENCES stock_locations(id) ON DELETE RESTRICT,
    location_code VARCHAR(50) NOT NULL,
    location_name VARCHAR(150),
    location_type SMALLINT NOT NULL DEFAULT 0,
    capacity_units DECIMAL(18, 4),
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_location_branch_code UNIQUE (branch_id, location_code),
    CONSTRAINT uq_location_id_branch UNIQUE (id, branch_id),
    CONSTRAINT chk_location_type CHECK (location_type BETWEEN 0 AND 5),
    CONSTRAINT fk_location_parent_branch FOREIGN KEY (parent_location_id, branch_id)
        REFERENCES stock_locations(id, branch_id) ON DELETE RESTRICT,
    CONSTRAINT chk_location_parent_not_self CHECK (parent_location_id IS NULL OR parent_location_id <> id) );
CREATE INDEX IF NOT EXISTS idx_locations_branch ON stock_locations(branch_id, is_active);
CREATE INDEX IF NOT EXISTS idx_locations_institution ON stock_locations(institution_id, is_active);
CREATE INDEX IF NOT EXISTS idx_locations_parent ON stock_locations(parent_location_id) WHERE parent_location_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_locations_type ON stock_locations(location_type);
COMMENT ON TABLE stock_locations IS 'Şube içi stok lokasyonları (raf, reyon, bölme, karantina, WIP). Hiyerarşik yapı parent_location_id ile.';
COMMENT ON COLUMN stock_locations.location_type IS '0=STORAGE, 1=PICKING, 2=RECEIVING, 3=SHIPPING, 4=QUARANTINE, 5=WIP';

-- Sube bazli stok durumlari (parti/lot bazinda)
CREATE TABLE IF NOT EXISTS listing_branch_stock (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    listing_id UUID NOT NULL,
    branch_id UUID NOT NULL,
    lot_no VARCHAR(50),
    expiry_date DATE,
    location_id UUID REFERENCES stock_locations(id) ON DELETE RESTRICT,
    wip_quantity INTEGER NOT NULL DEFAULT 0 CHECK (wip_quantity >= 0),
    qc_hold_quantity INTEGER NOT NULL DEFAULT 0 CHECK (qc_hold_quantity >= 0),
    damaged_quantity INTEGER NOT NULL DEFAULT 0 CHECK (damaged_quantity >= 0),
    stock_quantity INTEGER NOT NULL DEFAULT 0 CHECK (stock_quantity >= 0),
    reserved_quantity INTEGER NOT NULL DEFAULT 0 CHECK (reserved_quantity >= 0),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_lbs_allocations_lte_stock
        CHECK (reserved_quantity + wip_quantity + qc_hold_quantity + damaged_quantity <= stock_quantity),
    CONSTRAINT fk_lbs_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_lbs_branch FOREIGN KEY (branch_id, institution_id)
        REFERENCES institution_branches (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_reserved_lte_stock CHECK (reserved_quantity <= stock_quantity) );
CREATE UNIQUE INDEX IF NOT EXISTS uq_lbs_item ON listing_branch_stock (listing_id, branch_id,
    (COALESCE(location_id, '00000000-0000-0000-0000-000000000000'::uuid)), (COALESCE(lot_no, '')));
CREATE INDEX IF NOT EXISTS idx_lbs_branch ON listing_branch_stock(branch_id);
CREATE INDEX IF NOT EXISTS idx_lbs_expiry ON listing_branch_stock(expiry_date)
    WHERE expiry_date IS NOT NULL AND stock_quantity > 0;
COMMENT ON COLUMN listing_branch_stock.expiry_date IS 'Son kullanma tarihi (gıda/ilaç/kimya). FEFO için kullanılır.';

-- Cift tarafli stok hareketleri
CREATE TABLE IF NOT EXISTS stock_movements (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL,
    listing_id UUID NOT NULL,
    branch_id UUID NOT NULL,
    lot_no VARCHAR(50),
    production_run_id UUID,
    movement_type SMALLINT NOT NULL,
    quantity_delta INTEGER NOT NULL CHECK (quantity_delta <> 0),
    reference_type SMALLINT,
    reference_id UUID,
    performed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_sm_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_sm_branch FOREIGN KEY (branch_id, institution_id)
        REFERENCES institution_branches (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_sm_reference_pair CHECK ((reference_type IS NULL) = (reference_id IS NULL)),
    CONSTRAINT chk_movement_delta_sign CHECK (
        (movement_type IN (0, 3) AND quantity_delta > 0) OR
        (movement_type IN (1, 2) AND quantity_delta < 0) OR
        (movement_type = 4) ) );
CREATE INDEX IF NOT EXISTS idx_stock_movements_listing_branch ON stock_movements(listing_id, branch_id);
CREATE INDEX IF NOT EXISTS idx_stock_movements_reference ON stock_movements(reference_type, reference_id);
CREATE INDEX IF NOT EXISTS idx_sm_production_run ON stock_movements(production_run_id) WHERE production_run_id IS NOT NULL;
COMMENT ON COLUMN stock_movements.production_run_id IS
    'Bu hareket bir üretim partisinden geldiyse ilgili production_runs.id.';
-- NOT: production_run_id FK'si production_runs (029) sonrası 099_post_links.sql'de eklenir.

-- STOK SAYIM BELGESI
CREATE TABLE IF NOT EXISTS stock_count_documents (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    branch_id UUID NOT NULL REFERENCES institution_branches(id) ON DELETE RESTRICT,
    document_number VARCHAR(50) NOT NULL,
    count_date DATE NOT NULL DEFAULT CURRENT_DATE,
    count_status SMALLINT NOT NULL DEFAULT 0,
    performed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    approved_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    posted_at TIMESTAMP WITH TIME ZONE,
    CONSTRAINT uq_scd_institution_number UNIQUE (institution_id, document_number),
    CONSTRAINT chk_scd_status CHECK (count_status BETWEEN 0 AND 3),
    CONSTRAINT chk_scd_two_people CHECK (approved_by_user_id IS NULL OR approved_by_user_id <> performed_by_user_id));
CREATE INDEX IF NOT EXISTS idx_scd_branch ON stock_count_documents(branch_id, count_date DESC);
CREATE INDEX IF NOT EXISTS idx_scd_status ON stock_count_documents(institution_id, count_status) WHERE count_status IN (0, 1);

CREATE TABLE IF NOT EXISTS stock_count_lines (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    document_id UUID NOT NULL REFERENCES stock_count_documents(id) ON DELETE RESTRICT,
    listing_id UUID NOT NULL,
    institution_id INTEGER NOT NULL,
    branch_id UUID NOT NULL,
    lot_no VARCHAR(50),
    location_id UUID REFERENCES stock_locations(id) ON DELETE RESTRICT,
    system_quantity INTEGER NOT NULL CHECK (system_quantity >= 0),
    counted_quantity INTEGER NOT NULL CHECK (counted_quantity >= 0),
    difference INTEGER GENERATED ALWAYS AS (counted_quantity - system_quantity) STORED,
    notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_scl_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings(id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_scl_branch FOREIGN KEY (branch_id, institution_id)
        REFERENCES institution_branches(id, institution_id) ON DELETE RESTRICT);
CREATE INDEX IF NOT EXISTS idx_scl_document ON stock_count_lines(document_id);
CREATE INDEX IF NOT EXISTS idx_scl_diff ON stock_count_lines(document_id, difference) WHERE difference <> 0;
COMMENT ON TABLE stock_count_documents IS 'Stok sayım belgeleri. DRAFT → COUNTED → POSTED akışı.';
COMMENT ON TABLE stock_count_lines IS 'Sayım satırları: sistem vs fiziksel fark.';

-- SUBELER ARASI TRANSFER
CREATE TABLE IF NOT EXISTS stock_transfers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    transfer_number VARCHAR(50) NOT NULL,
    from_branch_id UUID NOT NULL REFERENCES institution_branches(id) ON DELETE RESTRICT,
    to_branch_id UUID NOT NULL REFERENCES institution_branches(id) ON DELETE RESTRICT,
    transfer_status SMALLINT NOT NULL DEFAULT 0,
    requested_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    approved_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    shipped_at TIMESTAMP WITH TIME ZONE,
    received_at TIMESTAMP WITH TIME ZONE,
    notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_st_institution_number UNIQUE (institution_id, transfer_number),
    CONSTRAINT chk_st_from_to_distinct CHECK (from_branch_id <> to_branch_id),
    CONSTRAINT chk_st_status CHECK (transfer_status BETWEEN 0 AND 3));
CREATE INDEX IF NOT EXISTS idx_st_from_branch ON stock_transfers(from_branch_id, transfer_status);
CREATE INDEX IF NOT EXISTS idx_st_to_branch ON stock_transfers(to_branch_id, transfer_status);
CREATE INDEX IF NOT EXISTS idx_st_status ON stock_transfers(institution_id, transfer_status);

CREATE TABLE IF NOT EXISTS stock_transfer_lines (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    transfer_id UUID NOT NULL REFERENCES stock_transfers(id) ON DELETE RESTRICT,
    listing_id UUID NOT NULL,
    institution_id INTEGER NOT NULL,
    lot_no VARCHAR(50),
    quantity INTEGER NOT NULL CHECK (quantity > 0),
    received_quantity INTEGER DEFAULT 0 CHECK (received_quantity >= 0),
    notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_stl_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings(id, institution_id) ON DELETE RESTRICT);
CREATE INDEX IF NOT EXISTS idx_stl_transfer ON stock_transfer_lines(transfer_id);
COMMENT ON TABLE stock_transfers IS 'Şubeler arası stok transfer belgesi.';
COMMENT ON TABLE stock_transfer_lines IS 'Transfer satırları: çıkan ve giren miktar.';

-- STOK REZERVASYON TABLOSU
CREATE TABLE IF NOT EXISTS stock_reservations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    branch_id UUID NOT NULL REFERENCES institution_branches(id) ON DELETE RESTRICT,
    listing_id UUID NOT NULL,
    lot_no VARCHAR(50),
    location_id UUID REFERENCES stock_locations(id) ON DELETE RESTRICT,
    order_item_id UUID REFERENCES order_items(id) ON DELETE RESTRICT,
    reservation_type SMALLINT NOT NULL DEFAULT 0,
    quantity INTEGER NOT NULL CHECK (quantity > 0),
    reservation_status SMALLINT NOT NULL DEFAULT 0,
    expires_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    resolved_at TIMESTAMP WITH TIME ZONE,
    CONSTRAINT fk_sr_listing FOREIGN KEY (listing_id, institution_id)
        REFERENCES listings(id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_sr_branch FOREIGN KEY (branch_id, institution_id)
        REFERENCES institution_branches(id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_sr_type CHECK (reservation_type BETWEEN 0 AND 2),
    CONSTRAINT chk_sr_status CHECK (reservation_status BETWEEN 0 AND 2),
    CONSTRAINT chk_sr_resolved CHECK (
        (reservation_status = 0 AND resolved_at IS NULL) OR
        (reservation_status IN (1, 2) AND resolved_at IS NOT NULL)));
CREATE INDEX IF NOT EXISTS idx_sr_order_item ON stock_reservations(order_item_id) WHERE order_item_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_sr_active ON stock_reservations(institution_id, branch_id, listing_id)
    WHERE reservation_status = 0;
CREATE INDEX IF NOT EXISTS idx_sr_expiry ON stock_reservations(expires_at)
    WHERE reservation_status = 0 AND expires_at IS NOT NULL;
COMMENT ON TABLE stock_reservations IS
    'Stok rezervasyonları (sipariş/transfer/üretim). listing_branch_stock.reserved_quantity ile senkron.';

COMMIT;