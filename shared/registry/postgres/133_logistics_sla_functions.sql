-- ============================================================================
-- 133_logistics_sla_functions.sql
-- Lojistik SLA ihlali otomatik tespiti.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- SLA ihlali otomatik tespiti
CREATE OR REPLACE FUNCTION fn_check_shipment_sla() RETURNS TRIGGER AS $$ DECLARE
    c_evt_delivered           CONSTANT SMALLINT := 3;
    c_ship_delivered          CONSTANT SMALLINT := 4;
    c_metric_delivery_latency CONSTANT SMALLINT := 0;
    c_unit_hours              CONSTANT SMALLINT := 2;
    v_ship logistics_shipment_details%ROWTYPE; v_order_created TIMESTAMP WITH TIME ZONE;
    v_responsible INTEGER; v_elapsed NUMERIC(12, 4); BEGIN IF NEW.event_type <> c_evt_delivered THEN RETURN NULL; END IF;
    SELECT * INTO v_ship FROM logistics_shipment_details WHERE order_id = NEW.order_id FOR UPDATE;
    IF NOT FOUND THEN RETURN NULL;
    END IF; IF v_ship.logistics_shipment_detail_status = c_ship_delivered THEN RETURN NULL;  END IF;
    IF v_ship.sla_target_hours IS NOT NULL THEN
        v_responsible := COALESCE(v_ship.carrier_institution_id, v_ship.seller_institution_id);
        IF v_responsible IS NOT NULL THEN SELECT created_at INTO v_order_created FROM marketplace_orders WHERE id = NEW.order_id;
            v_elapsed := ROUND(EXTRACT(EPOCH FROM (NEW.occurred_at - v_order_created))::NUMERIC / 3600.0, 4);
            IF v_elapsed < 0 THEN RAISE EXCEPTION 'Teslim zamanı sipariş zamanından önce olamaz! order_id: %, olay zamanı: %',
                NEW.order_id, NEW.occurred_at; END IF; INSERT INTO institution_sla_metrics (
                institution_id, metric_type, target_value, actual_value, unit_of_measure, is_violated, measured_at, notes)
            VALUES ( v_responsible, c_metric_delivery_latency, v_ship.sla_target_hours, v_elapsed,
                c_unit_hours, v_elapsed > v_ship.sla_target_hours, NEW.occurred_at, 'order_id=' || NEW.order_id); END IF; END IF;
    UPDATE logistics_shipment_details SET logistics_shipment_detail_status = c_ship_delivered, updated_at = CURRENT_TIMESTAMP
    WHERE order_id = NEW.order_id; RETURN NULL; END; $$ LANGUAGE plpgsql;

COMMIT;