-- ============================================================================
-- 025_logistics.sql
-- Lojistik sevkiyat detayları ve durum olayları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Gonderi detaylari (siparis duzeyi): lojistik hizmeti veya mal teslimati
CREATE TABLE IF NOT EXISTS logistics_shipment_details (
    order_id UUID PRIMARY KEY REFERENCES marketplace_orders(id) ON DELETE RESTRICT,
    seller_institution_id INTEGER,
    origin_branch_id UUID,
    origin_country_code SMALLINT NOT NULL,
    destination_country_code SMALLINT NOT NULL,
    destination_address TEXT NOT NULL,
    destination_lat DECIMAL(9, 6),
    destination_lng DECIMAL(9, 6),
    weight_kg DECIMAL(10, 3) CHECK (weight_kg IS NULL OR weight_kg > 0),
    volume_m3 DECIMAL(10, 3) CHECK (volume_m3 IS NULL OR volume_m3 > 0),
    carrier_institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    carrier_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    tracking_number VARCHAR(100),
    customs_declaration_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    sla_target_hours INTEGER CHECK (sla_target_hours IS NULL OR sla_target_hours > 0),
    logistics_shipment_detail_status SMALLINT NOT NULL DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_lsd_order_inst FOREIGN KEY (order_id, seller_institution_id)
        REFERENCES marketplace_orders (id, seller_institution_id) ON DELETE RESTRICT,
    CONSTRAINT fk_lsd_origin_branch FOREIGN KEY (origin_branch_id, seller_institution_id)
        REFERENCES institution_branches (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_lsd_cross_border CHECK (origin_country_code = destination_country_code OR customs_declaration_media_id IS NOT NULL) );
CREATE INDEX IF NOT EXISTS idx_lsd_carrier ON logistics_shipment_details(carrier_institution_id, logistics_shipment_detail_status);

-- Gonderi durum olaylari
CREATE TABLE IF NOT EXISTS logistics_status_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL REFERENCES marketplace_orders(id) ON DELETE RESTRICT,
    event_type SMALLINT NOT NULL DEFAULT 0,
    event_lat DECIMAL(9, 6),
    event_lng DECIMAL(9, 6),
    proof_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    recorded_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    notes TEXT,
    occurred_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_logistics_events_order ON logistics_status_events(order_id, occurred_at);

COMMIT;