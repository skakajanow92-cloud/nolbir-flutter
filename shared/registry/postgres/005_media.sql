-- ============================================================================
-- 005_media.sql
-- Medya varlıkları ve depolama referansları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Sistemin tum media bilgilerini tutar
CREATE TABLE IF NOT EXISTS media_assets (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    category SMALLINT NOT NULL,
    purpose SMALLINT,
    entity_type SMALLINT,
    entity_id VARCHAR(64),
    visibility SMALLINT NOT NULL DEFAULT 0,
    minio_bucket SMALLINT NOT NULL,
    minio_object_key TEXT NOT NULL,
    transcoding_status SMALLINT DEFAULT 0,
    segment_count INTEGER,
    segment_duration_seconds INTEGER DEFAULT 6,
    thumbnail_object_key TEXT,
    duration_seconds NUMERIC(8,2),
    scan_result SMALLINT,
    scanned_at TIMESTAMP WITH TIME ZONE,
    transcode_error TEXT,
    mime_type SMALLINT NOT NULL,
    file_size_bytes BIGINT NOT NULL,
    media_status SMALLINT NOT NULL DEFAULT 0,
    expires_at TIMESTAMP WITH TIME ZONE,
    deleted_at TIMESTAMP WITH TIME ZONE,
    purge_after TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_media_assets_owner
    ON media_assets(owner_user_id, category) WHERE media_status <> 3;
CREATE INDEX IF NOT EXISTS idx_media_assets_entity
    ON media_assets(entity_type, entity_id) WHERE entity_type IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_media_assets_expiry
    ON media_assets(expires_at) WHERE expires_at IS NOT NULL AND media_status IN (0, 1);
CREATE INDEX IF NOT EXISTS idx_media_assets_purge
    ON media_assets(purge_after) WHERE purge_after IS NOT NULL AND media_status <> 3;

-- MinIO DOSYA DEPOLAMA REFERANSLARI
CREATE TABLE IF NOT EXISTS media_asset_storage_refs (
    media_asset_id UUID PRIMARY KEY REFERENCES media_assets(id) ON DELETE RESTRICT,
    storage_backend VARCHAR(20) NOT NULL DEFAULT 'MINIO',
    bucket_name VARCHAR(100) NOT NULL,
    object_key VARCHAR(500) NOT NULL,
    content_type VARCHAR(100),
    size_bytes BIGINT CHECK (size_bytes IS NULL OR size_bytes >= 0),
    checksum_sha256 VARCHAR(64),
    uploaded_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT unq_bucket_object UNIQUE (bucket_name, object_key));

COMMIT;