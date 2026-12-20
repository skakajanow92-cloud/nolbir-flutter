-- ============================================================================
-- 031_iot_staging.sql
-- IoT / telemetri ham veri staging alanı.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- 4. IoT / TELEMETRİ HAM VERİ STAGING
CREATE TABLE IF NOT EXISTS iot_telemetry_staging (
    id BIGSERIAL PRIMARY KEY,
    device_reference VARCHAR(100) NOT NULL,
    metric_name VARCHAR(50) NOT NULL,
    metric_value DOUBLE PRECISION,
    metric_payload JSONB,
    received_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    exported_to_influx BOOLEAN NOT NULL DEFAULT false,
    exported_at TIMESTAMP WITH TIME ZONE );
CREATE INDEX IF NOT EXISTS idx_iot_staging_pending ON iot_telemetry_staging (exported_to_influx, received_at) WHERE exported_to_influx = false;
CREATE INDEX IF NOT EXISTS idx_iot_staging_device ON iot_telemetry_staging (device_reference, received_at);

-- NOT: Bu tablo YÜKSEK HACİMLİ ve KISA ÖMÜRLÜ bir staging alanı — hard-delete
-- yasağı burada UYGULANMAZ (append-only muhasebe/log verisi değil, ham telemetri
-- aktarım tamponu). Python worker, exported_to_influx=true olan ve N günden eski
-- satırları düzenli olarak temizler (bu tek istisnai tablo).

COMMIT;