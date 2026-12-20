-- ============================================================================
-- 017_contracts.sql
-- Dijital sözleşme şablonları ve kabul logları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Sozlesme sablonlari ve versiyon yonetimi
CREATE TABLE IF NOT EXISTS digital_contracts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    contract_type SMALLINT NOT NULL,
    country_code SMALLINT,
    title VARCHAR(200) NOT NULL,
    digital_contract_version VARCHAR(20) NOT NULL,
    content_text TEXT NOT NULL,
    content_sha256 VARCHAR(64) NOT NULL,
    media_asset_id UUID REFERENCES media_assets(id),
    is_active BOOLEAN NOT NULL DEFAULT true,
    effective_date TIMESTAMP WITH TIME ZONE NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE UNIQUE INDEX IF NOT EXISTS uq_dc_type_country_version
    ON digital_contracts (contract_type, (COALESCE(country_code, -1)), digital_contract_version);

-- Onay loglari (KVKK / hukuki gecerlilik)
CREATE TABLE IF NOT EXISTS contract_acceptances (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    contract_id UUID NOT NULL REFERENCES digital_contracts(id) ON DELETE RESTRICT,
    signer_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    signer_role SMALLINT NOT NULL DEFAULT 0,
    institution_id INTEGER REFERENCES institutions(id) ON DELETE RESTRICT,
    signer_ip VARCHAR(64) NOT NULL,
    content_sha256 VARCHAR(64) NOT NULL,
    signed_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP );
CREATE UNIQUE INDEX IF NOT EXISTS uq_contract_acceptance
    ON contract_acceptances (contract_id, signer_user_id, (COALESCE(institution_id, 0)));
CREATE INDEX IF NOT EXISTS idx_ca_signer ON contract_acceptances(signer_user_id);

COMMIT;