-- ============================================================================
-- 000_extensions.sql
-- Schema ve gerekli PostgreSQL extension'ları.
-- Bu dosya tüm diğer dosyalardan önce çalıştırılmalıdır.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

CREATE EXTENSION IF NOT EXISTS "uuid-ossp" SCHEMA nolbir_flutter;
CREATE EXTENSION IF NOT EXISTS pgcrypto SCHEMA nolbir_flutter;

COMMIT;  
