-- ============================================================================
-- 001_system_infrastructure.sql
-- Sistem altyapısı: sync routing, outbox, audit log, setup state, harici ref.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Kombine sistemlerin dis kaynak senkronizasyon bilgilerini tutar
CREATE TABLE IF NOT EXISTS sync_routing_rules (
    id SERIAL PRIMARY KEY,
    table_name VARCHAR(100) UNIQUE NOT NULL,
    target_systems SMALLINT[] NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT true,
    notes TEXT );

-- 2. OUTBOX TABLOSU — tüm değişiklikler önce buraya, sonra RabbitMQ'ya
CREATE TABLE IF NOT EXISTS sync_outbox (
    id BIGSERIAL PRIMARY KEY,
    aggregate_type VARCHAR(100) NOT NULL,
    aggregate_id TEXT NOT NULL,
    operation SMALLINT NOT NULL,
    payload JSONB NOT NULL,
    target_systems SMALLINT[] NOT NULL,
    sync_outbox_status SMALLINT NOT NULL DEFAULT 0,
    attempt_count INTEGER NOT NULL DEFAULT 0,
    last_error TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    processed_at TIMESTAMP WITH TIME ZONE );
CREATE INDEX IF NOT EXISTS idx_outbox_pending ON sync_outbox (sync_outbox_status, created_at) WHERE sync_outbox_status = 0;
CREATE INDEX IF NOT EXISTS idx_outbox_aggregate ON sync_outbox (aggregate_type, aggregate_id);

-- Sistemin Log gecmisini tutar
CREATE TABLE IF NOT EXISTS audit_logs (
    id BIGSERIAL PRIMARY KEY,
    table_name TEXT NOT NULL,
    record_id TEXT NOT NULL,
    action SMALLINT NOT NULL,
    old_data JSONB,
    new_data JSONB,
    changed_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE INDEX IF NOT EXISTS idx_audit_logs_table_record ON audit_logs(table_name, record_id);

-- Sistem kurulumu (genesis) tamamlandı mı?
CREATE TABLE IF NOT EXISTS system_setup_state (
    id SMALLINT PRIMARY KEY DEFAULT 1 CHECK (id = 1),
    genesis_completed BOOLEAN NOT NULL DEFAULT false,
    docs_completed BOOLEAN NOT NULL DEFAULT false,
    docs_completed_at TIMESTAMP WITH TIME ZONE,
    financial_completed BOOLEAN NOT NULL DEFAULT false,
    financial_completed_at TIMESTAMP WITH TIME ZONE,
    genesis_completed_at TIMESTAMP WITH TIME ZONE,
    founder_user_id INTEGER,
    platform_institution_id INTEGER,
    genesis_meta JSONB NOT NULL DEFAULT '{}'::jsonb,
    secondary_institutions JSONB NOT NULL DEFAULT '[]'::jsonb,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP);
-- NOT: founder_user_id / platform_institution_id FK'leri users/institutions
-- dosyaları oluştuktan sonra 099_post_links.sql içinde eklenir.

-- HARİCİ SİSTEM KİMLİK EŞLEMESİ (Postgres id <-> Mongo _id / Neo4j node id)
CREATE TABLE IF NOT EXISTS external_read_model_refs (
    id BIGSERIAL PRIMARY KEY,
    aggregate_type VARCHAR(100) NOT NULL,
    aggregate_id TEXT NOT NULL,
    target_system VARCHAR(20) NOT NULL,
    external_ref TEXT NOT NULL,
    synced_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT unq_external_ref UNIQUE (aggregate_type, aggregate_id, target_system));
CREATE INDEX IF NOT EXISTS idx_external_refs_lookup ON external_read_model_refs (aggregate_type, aggregate_id);

COMMIT;