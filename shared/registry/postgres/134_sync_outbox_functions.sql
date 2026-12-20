-- ============================================================================
-- 134_sync_outbox_functions.sql
-- Senkronizasyon outbox: hassas kolonların payload'dan çıkarılması ve
-- generik olay üretme trigger'ı.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Hassas kolonlar payload'dan çıkarılır
CREATE OR REPLACE FUNCTION fn_sync_excluded_columns(p_table TEXT) RETURNS TEXT[] AS $$ SELECT CASE p_table
        WHEN 'users' THEN ARRAY['password_hash', 'digital_pin', 'provisioning_error']
        WHEN 'real_world_accounts' THEN ARRAY['iban_or_account_no'] WHEN 'user_country_documents' THEN ARRAY['document_number']
        WHEN 'wallets' THEN ARRAY['balance'] WHEN 'real_world_account_movements' THEN ARRAY['counterparty_account']
        WHEN 'institution_employment_applications' THEN ARRAY['proposed_monthly_salary']
        WHEN 'fixed_assets' THEN ARRAY['title_deed_no', 'address', 'latitude', 'longitude']
        WHEN 'user_profile_photo_verifications' THEN ARRAY['reviewed_by_user_id']
        WHEN 'financial_requests' THEN ARRAY['request_details'] ELSE ARRAY[]::TEXT[] END; $$ LANGUAGE sql IMMUTABLE;

-- GENERİK OLAY ÜRETME FONKSİYONU
CREATE OR REPLACE FUNCTION fn_emit_sync_event() RETURNS TRIGGER AS $$ DECLARE
    c_op_insert  CONSTANT SMALLINT := 0; c_op_update  CONSTANT SMALLINT := 1;  c_op_delete  CONSTANT SMALLINT := 2;
    c_insert_only_targets CONSTANT SMALLINT[] := ARRAY[5, 6]; v_table TEXT; v_targets SMALLINT[]; v_op SMALLINT; v_excluded TEXT[];
    v_old JSONB; v_new JSONB; v_row JSONB; v_id  TEXT; v_part TEXT; v_outbox_id BIGINT; i INTEGER; BEGIN
    SELECT c.relname INTO v_table FROM pg_class c WHERE c.oid = COALESCE(pg_partition_root(TG_RELID::regclass), TG_RELID::regclass)::oid;
    SELECT target_systems INTO v_targets FROM sync_routing_rules WHERE table_name = v_table AND is_active;
    IF v_targets IS NULL THEN RETURN NULL; END IF; v_excluded := fn_sync_excluded_columns(v_table); IF TG_OP = 'INSERT' THEN
        v_op  := c_op_insert; v_row := to_jsonb(NEW) - v_excluded; ELSIF TG_OP = 'UPDATE' THEN v_op  := c_op_update;
        v_new := to_jsonb(NEW) - v_excluded; v_old := to_jsonb(OLD) - v_excluded;
        IF (v_new - 'updated_at') = (v_old - 'updated_at') THEN RETURN NULL; END IF; v_row := v_new;
        IF v_table = 'media_assets' THEN v_targets := ARRAY(SELECT t FROM unnest(v_targets) AS t WHERE t NOT IN (6, 7));
        END IF; ELSE  v_op  := c_op_delete; v_row := to_jsonb(OLD) - v_excluded; END IF;
    IF v_op <> c_op_insert THEN v_targets := ARRAY(SELECT t FROM unnest(v_targets) AS t WHERE NOT (t = ANY (c_insert_only_targets)));
    END IF; IF COALESCE(array_length(v_targets, 1), 0) = 0 THEN RETURN NULL; END IF;
    IF TG_NARGS = 0 THEN v_id := to_jsonb(CASE WHEN v_op = c_op_delete THEN OLD ELSE NEW END) ->> 'id';
    ELSE FOR i IN 0 .. TG_NARGS - 1 LOOP
        IF v_op = c_op_delete THEN v_part := to_jsonb(OLD) ->> TG_ARGV[i]; ELSE v_part := to_jsonb(NEW) ->> TG_ARGV[i];
            END IF; v_id := CASE WHEN i = 0 THEN v_part ELSE v_id || ':' || v_part END; END LOOP; END IF; IF v_id IS NULL THEN
        RAISE EXCEPTION 'Senkron kimliği üretilemedi (tablo: %, anahtar kolonlar eksik veya NULL)', v_table; END IF;
    INSERT INTO sync_outbox (aggregate_type, aggregate_id, operation, payload, target_systems)
    VALUES (v_table, v_id, v_op, v_row, v_targets) RETURNING id INTO v_outbox_id;
    PERFORM pg_notify('sync_outbox_channel', v_outbox_id::text); RETURN NULL; END;
    $$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, nolbir_flutter;

COMMIT;