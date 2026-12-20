-- ============================================================================
-- 132_education_booking_functions.sql
-- Rezervasyon kapasite denetimi, eğitim kontenjan sayacı senkronu ve denetimi.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Sayaç ile gerçek rezervasyonlar tutarlı mı?
CREATE OR REPLACE FUNCTION fn_audit_booking_capacity()
RETURNS TABLE (o_slot_id UUID, o_listing_id UUID, o_recorded_booked INTEGER, o_actual_booked BIGINT) AS $$
    SELECT s.id, s.listing_id, s.booked_capacity, COALESCE(SUM(COALESCE(d.guest_or_party_count, 1)), 0)
    FROM booking_availability_slots s LEFT JOIN booking_details d ON d.availability_slot_id = s.id AND d.cancelled_at IS NULL
    GROUP BY s.id, s.listing_id, s.booked_capacity HAVING s.booked_capacity <> COALESCE(SUM(COALESCE(d.guest_or_party_count, 1)), 0);
    $$ LANGUAGE sql STABLE;

-- Kayıt sayacı senkronizasyonu
CREATE OR REPLACE FUNCTION fn_sync_enrollment_count() RETURNS TRIGGER AS $$ DECLARE
    c_enr_released CONSTANT SMALLINT := 3;
    v_old_holds BOOLEAN := FALSE; v_new_holds BOOLEAN := FALSE; v_same_listing BOOLEAN := FALSE; v_rows INTEGER; BEGIN
    IF TG_OP IN ('UPDATE', 'DELETE') THEN v_old_holds := OLD.enrollment_status <> c_enr_released; END IF;
    IF TG_OP IN ('INSERT', 'UPDATE') THEN v_new_holds := NEW.enrollment_status <> c_enr_released; END IF;
    v_same_listing := (TG_OP = 'UPDATE' AND OLD.listing_id = NEW.listing_id);
    IF v_old_holds AND NOT (v_same_listing AND v_new_holds) THEN UPDATE education_program_details
        SET current_enrollment = current_enrollment - 1, updated_at = CURRENT_TIMESTAMP
        WHERE listing_id = OLD.listing_id AND current_enrollment > 0; GET DIAGNOSTICS v_rows = ROW_COUNT;
        IF v_rows = 0 THEN RAISE EXCEPTION 'Kontenjan sayacı tutarsız (düşülecek kayıt yok)! listing_id: %', OLD.listing_id; END IF; END IF;
    IF v_new_holds AND NOT (v_same_listing AND v_old_holds) THEN UPDATE education_program_details
        SET current_enrollment = current_enrollment + 1, updated_at = CURRENT_TIMESTAMP
        WHERE listing_id = NEW.listing_id AND (max_enrollment IS NULL OR current_enrollment < max_enrollment);
        GET DIAGNOSTICS v_rows = ROW_COUNT; IF v_rows = 0 THEN
            IF NOT EXISTS (SELECT 1 FROM education_program_details WHERE listing_id = NEW.listing_id) THEN
                RAISE EXCEPTION 'Eğitim programı bulunamadı! listing_id: %', NEW.listing_id; END IF;
            RAISE EXCEPTION 'Kontenjan dolu! listing_id: %', NEW.listing_id; END IF; END IF; RETURN NULL; END; $$ LANGUAGE plpgsql;

-- Sayaç ile gerçek kayıtlar tutarlı mı?
CREATE OR REPLACE FUNCTION fn_audit_enrollment_counts()
RETURNS TABLE (o_listing_id UUID, o_recorded INTEGER, o_actual BIGINT) AS $$
    SELECT p.listing_id, p.current_enrollment, COUNT(e.id) FILTER (WHERE e.enrollment_status <> 3)
    FROM education_program_details p LEFT JOIN education_enrollments e ON e.listing_id = p.listing_id
    GROUP BY p.listing_id, p.current_enrollment
    HAVING p.current_enrollment <> COUNT(e.id) FILTER (WHERE e.enrollment_status <> 3); $$ LANGUAGE sql STABLE;

COMMIT;