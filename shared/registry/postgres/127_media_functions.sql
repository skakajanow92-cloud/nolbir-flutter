-- ============================================================================
-- 127_media_functions.sql
-- Medya yaşam döngüsü: TTL otomatik ayarı, süresi dolmuşları soft-delete,
-- purge zamanı gelmişleri hard-delete işaretleme.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- media_assets: kategoriye göre TTL otomatik ayarla
CREATE OR REPLACE FUNCTION fn_media_assets_before_insert() RETURNS TRIGGER AS $$ DECLARE c_cat_reel CONSTANT SMALLINT := 20;
    c_cat_photo CONSTANT SMALLINT := 21; c_cat_story CONSTANT SMALLINT := 22; c_cat_profile CONSTANT SMALLINT := 23;
    c_cat_dm CONSTANT SMALLINT := 24; c_cat_second_hand CONSTANT SMALLINT := 25; c_cat_dating CONSTANT SMALLINT := 26; BEGIN
    IF NEW.expires_at IS NULL THEN IF NEW.category = c_cat_story THEN NEW.expires_at := NEW.created_at + INTERVAL '24 hours';
        ELSIF NEW.category = c_cat_dm THEN NEW.expires_at := NEW.created_at + INTERVAL '30 days';
        ELSIF NEW.category IN (c_cat_reel, c_cat_photo, c_cat_second_hand, c_cat_dating) THEN
            NEW.expires_at := NEW.created_at + INTERVAL '365 days'; END IF;
    END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- TTL dolmuş medyaları soft-delete eder
CREATE OR REPLACE FUNCTION fn_expire_media_assets(p_batch_size INTEGER DEFAULT 1000) RETURNS INTEGER AS $$ DECLARE
    v_count INTEGER; BEGIN WITH expired AS ( SELECT id FROM media_assets WHERE media_status IN (0, 1)
        AND expires_at IS NOT NULL AND expires_at <= CURRENT_TIMESTAMP ORDER BY expires_at LIMIT p_batch_size
        FOR UPDATE SKIP LOCKED ) UPDATE media_assets ma SET media_status = 3,
        deleted_at = CURRENT_TIMESTAMP, purge_after = CURRENT_TIMESTAMP + INTERVAL '30 days', updated_at = CURRENT_TIMESTAMP
    FROM expired WHERE ma.id = expired.id; GET DIAGNOSTICS v_count = ROW_COUNT; RETURN v_count; END; $$ LANGUAGE plpgsql;

-- Purge zamanı gelmiş medyaları hard-delete için işaretler
CREATE OR REPLACE FUNCTION fn_purge_media_assets(p_batch_size INTEGER DEFAULT 500) RETURNS TABLE
    (o_media_asset_id UUID, o_bucket_code SMALLINT, o_object_key TEXT, o_thumbnail_key TEXT) AS $$ BEGIN RETURN QUERY
    WITH purged AS ( SELECT id FROM media_assets WHERE media_status = 3
        AND purge_after IS NOT NULL AND purge_after <= CURRENT_TIMESTAMP ORDER BY purge_after LIMIT p_batch_size
        FOR UPDATE SKIP LOCKED ) UPDATE media_assets ma SET media_status = 4,
        updated_at = CURRENT_TIMESTAMP FROM purged WHERE ma.id = purged.id RETURNING ma.id,
    ma.minio_bucket, ma.minio_object_key, ma.thumbnail_object_key; END; $$ LANGUAGE plpgsql;

COMMIT;