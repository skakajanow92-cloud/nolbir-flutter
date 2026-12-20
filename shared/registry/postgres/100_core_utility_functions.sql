-- ============================================================================
-- 100_core_utility_functions.sql
-- Temel yardımcı fonksiyonlar: hard-delete engeli, updated_at, audit log,
-- para birimi doğrulaması, kurum bağlantı kontrolü.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

CREATE OR REPLACE FUNCTION prevent_hard_delete() RETURNS TRIGGER AS $$ BEGIN
    RAISE EXCEPTION 'Mimaride fiziki silme (DELETE) yasaktır! Soft-delete uygulayınız.';
    RETURN NULL; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION update_updated_at_column() RETURNS TRIGGER AS $$ BEGIN
    NEW.updated_at = CURRENT_TIMESTAMP; RETURN NEW; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_audit_log_changes() RETURNS TRIGGER AS $$ BEGIN
    IF (TG_OP = 'UPDATE') THEN
        INSERT INTO audit_logs (table_name, record_id, action, old_data, new_data)
        VALUES ( TG_TABLE_NAME, OLD.id::text, 1,
            to_jsonb(OLD) - 'password_hash' - 'digital_pin' - 'phone_no' - 'birth_date',
            to_jsonb(NEW) - 'password_hash' - 'digital_pin' - 'phone_no' - 'birth_date'
        ); RETURN NEW; ELSIF (TG_OP = 'DELETE') THEN
        INSERT INTO audit_logs (table_name, record_id, action, old_data)
        VALUES ( TG_TABLE_NAME, OLD.id::text, 2,
            to_jsonb(OLD) - 'password_hash' - 'digital_pin' - 'phone_no' - 'birth_date'
        ); RETURN OLD; END IF; RETURN NULL; END; $$ LANGUAGE plpgsql;

-- MERKEZİ PARA BİRİMİ DOĞRULAMASI: tanımlı ve aktif olmalı; ondalık hassasiyetini (decimal_places) döndürür
CREATE OR REPLACE FUNCTION fn_assert_valid_currency(p_currency SMALLINT) RETURNS SMALLINT AS $$ DECLARE
    v_decimals SMALLINT; v_active BOOLEAN; v_ready BOOLEAN; BEGIN
    IF p_currency IS NULL THEN RAISE EXCEPTION 'Para birimi boş olamaz!'; END IF;
    SELECT decimal_places, is_active, wallet_columns_provisioned INTO v_decimals, v_active, v_ready
    FROM supported_currencies WHERE currency_code = p_currency; IF NOT FOUND THEN
        RAISE EXCEPTION 'Desteklenmeyen para birimi: % (supported_currencies''te tanımlı değil).', p_currency; END IF;
    IF NOT v_active THEN RAISE EXCEPTION 'Para birimi % şu anda pasif (askıda), işlem yapılamaz.', p_currency; END IF;
    IF NOT v_ready THEN RAISE EXCEPTION 'Para birimi % tanımlı ama kullanıma hazır değil (wallet_columns_provisioned = false).',
    p_currency; END IF; RETURN v_decimals; END; $$ LANGUAGE plpgsql STABLE;
COMMENT ON FUNCTION fn_assert_valid_currency IS
    'Para birimi doğrulamasının TEK kapısı (whitelist + aktiflik). Ondalık hassasiyetini döndürür.';

-- SAVUNMA DERİNLİĞİ: işlem ve cüzdan eklenirken para birimi doğrudan tablo seviyesinde de doğrulanır
CREATE OR REPLACE FUNCTION fn_trg_validate_currency() RETURNS TRIGGER AS $$ BEGIN
    PERFORM fn_assert_valid_currency(NEW.currency); RETURN NEW; END; $$ LANGUAGE plpgsql;

-- 1) ORTAK YARDIMCI: kullanıcı, kuruma aktif bir bağla bağlı mı? (çalışan pozisyonu veya ortaklık)
CREATE OR REPLACE FUNCTION fn_is_user_affiliated_with_institution(p_user_id INTEGER, p_institution_id INTEGER)
RETURNS BOOLEAN AS $$ SELECT p_user_id IS NOT NULL AND p_institution_id IS NOT NULL AND (
    EXISTS (SELECT 1 FROM worker_institution_positions WHERE user_id = p_user_id AND institution_id = p_institution_id
        AND is_active) OR EXISTS (SELECT 1 FROM institution_shareholders WHERE user_id = p_user_id
            AND institution_id = p_institution_id AND is_active)); $$ LANGUAGE sql STABLE;

COMMIT;