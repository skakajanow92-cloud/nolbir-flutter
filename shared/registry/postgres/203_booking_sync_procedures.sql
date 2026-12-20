-- ============================================================================
-- 203_booking_sync_procedures.sql
-- Rezervasyon kapasite rezervasyonu/iadesi ve sync trigger bağlama.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- KAPASİTE REZERVASYON PROSEDÜRÜ (overbooking'i engeller)
CREATE OR REPLACE PROCEDURE sp_reserve_booking_slot( p_slot_id UUID, p_party_count INTEGER ) LANGUAGE plpgsql AS $$ DECLARE
    c_listing_approved CONSTANT SMALLINT := 1;
    v_slot booking_availability_slots%ROWTYPE; v_listing_status SMALLINT; v_listing_active BOOLEAN;
    v_verified_at TIMESTAMP WITH TIME ZONE; v_branch_active BOOLEAN; v_inst_active BOOLEAN; BEGIN
    IF p_party_count IS NULL OR p_party_count <= 0 THEN RAISE EXCEPTION 'Rezervasyon miktarı sıfırdan büyük olmalıdır!'; END IF;
    SELECT * INTO v_slot FROM booking_availability_slots WHERE id = p_slot_id FOR UPDATE; IF NOT FOUND THEN
        RAISE EXCEPTION 'Slot bulunamadı: %', p_slot_id; END IF; IF NOT v_slot.is_active THEN
        RAISE EXCEPTION 'Slot pasif: %', p_slot_id; END IF; IF v_slot.slot_start <= CURRENT_TIMESTAMP THEN
        RAISE EXCEPTION 'Slot başlamış veya geçmiş, rezervasyon yapılamaz (başlangıç: %)', v_slot.slot_start; END IF;
    SELECT listing_status, is_active INTO v_listing_status, v_listing_active
    FROM listings WHERE id = v_slot.listing_id;
    IF NOT FOUND OR NOT v_listing_active OR v_listing_status <> c_listing_approved THEN
        RAISE EXCEPTION 'İlan yayında değil veya aktif değil! listing_id: %', v_slot.listing_id; END IF;
    SELECT b.verified_at, b.is_active, i.is_active INTO v_verified_at, v_branch_active, v_inst_active
    FROM institution_branches b JOIN institutions i ON i.id = b.institution_id
    WHERE b.id = v_slot.branch_id AND b.institution_id = v_slot.institution_id;
    IF NOT FOUND OR v_verified_at IS NULL OR NOT v_branch_active OR NOT v_inst_active THEN
        RAISE EXCEPTION 'Şube veya kurum rezervasyona uygun değil (doğrulanmamış/pasif)! branch_id: %', v_slot.branch_id; END IF;
    IF v_slot.booked_capacity + p_party_count > v_slot.total_capacity THEN
        RAISE EXCEPTION 'Kapasite yetersiz! slot_id: %, kalan: %, talep: %',
            p_slot_id, v_slot.total_capacity - v_slot.booked_capacity, p_party_count; END IF;
    UPDATE booking_availability_slots SET booked_capacity = booked_capacity + p_party_count WHERE id = p_slot_id; END; $$;

CREATE OR REPLACE PROCEDURE sp_release_booking_slot( p_slot_id UUID, p_party_count INTEGER ) LANGUAGE plpgsql AS $$ DECLARE
    v_booked INTEGER; BEGIN IF p_party_count IS NULL OR p_party_count <= 0 THEN
        RAISE EXCEPTION 'İade miktarı sıfırdan büyük olmalıdır!'; END IF;
    SELECT booked_capacity INTO v_booked FROM booking_availability_slots WHERE id = p_slot_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Slot bulunamadı: %', p_slot_id; END IF;
    IF v_booked < p_party_count THEN RAISE EXCEPTION 'İade edilen miktar dolu kapasiteden fazla! slot_id: %, dolu: %, iade: %',
            p_slot_id, v_booked, p_party_count; END IF; UPDATE booking_availability_slots
    SET booked_capacity = booked_capacity - p_party_count WHERE id = p_slot_id; END; $$;

-- sync_routing_rules'taki her tabloya trigger bağlar
CREATE OR REPLACE PROCEDURE sp_attach_sync_triggers() LANGUAGE plpgsql AS $$ DECLARE r RECORD; v_reg  REGCLASS;
    v_args TEXT; BEGIN FOR r IN SELECT table_name FROM sync_routing_rules ORDER BY table_name LOOP
        v_reg := to_regclass(quote_ident(r.table_name)); IF v_reg IS NULL THEN
            RAISE NOTICE 'Tablo bulunamadı, atlandı: %', r.table_name; CONTINUE; END IF;
        SELECT string_agg(quote_literal(a.attname), ', ' ORDER BY array_position(i.indkey::int2[], a.attnum))
          INTO v_args FROM pg_index i JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = ANY (i.indkey::int2[])
        WHERE i.indrelid = v_reg AND i.indisprimary; IF v_args IS NULL THEN
            RAISE NOTICE 'Birincil anahtarı olmayan tablo, atlandı: %', r.table_name; CONTINUE; END IF;
        EXECUTE format('DROP TRIGGER IF EXISTS trg_sync_emit ON %s', v_reg); EXECUTE format(
            'CREATE TRIGGER trg_sync_emit AFTER INSERT OR UPDATE OR DELETE ON %s
             FOR EACH ROW EXECUTE FUNCTION fn_emit_sync_event(%s)', v_reg, v_args); END LOOP; END; $$;

COMMIT;