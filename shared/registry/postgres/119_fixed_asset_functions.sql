-- ============================================================================
-- 119_fixed_asset_functions.sql
-- Maddi varlık değerleme doğrulaması, güncel defter değeri senkronu,
-- değerleme ve elden çıkarma değişmezlik korumaları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- DEĞERLEME KAYDI DOĞRULAMASI
CREATE OR REPLACE FUNCTION fn_validate_fixed_asset_valuation() RETURNS TRIGGER AS $$ DECLARE
    v_asset fixed_assets%ROWTYPE; v_doc_asset UUID; BEGIN
    SELECT * INTO v_asset FROM fixed_assets WHERE id = NEW.fixed_asset_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Varlık bulunamadı: %', NEW.fixed_asset_id; END IF; IF NOT v_asset.is_active THEN
        RAISE EXCEPTION 'Elden çıkarılmış varlığa değerleme eklenemez! fixed_asset_id: %', NEW.fixed_asset_id; END IF;
    IF NEW.currency <> v_asset.acquisition_currency THEN RAISE EXCEPTION
        'Değerleme para birimi (%) varlığın para biriminden (%) farklı, çevrim kuralı tanımlı değil!',
            NEW.currency, v_asset.acquisition_currency; END IF; IF NEW.valuation_date > CURRENT_DATE THEN
        RAISE EXCEPTION 'Değerleme tarihi gelecekte olamaz: %', NEW.valuation_date; END IF;
    SELECT fixed_asset_id INTO v_doc_asset FROM fixed_asset_documents WHERE id = NEW.appraisal_document_id;
    IF v_doc_asset IS DISTINCT FROM NEW.fixed_asset_id THEN
        RAISE EXCEPTION 'Ekspertiz belgesi bu varlığa ait değil! document_id: %', NEW.appraisal_document_id; END IF;
    IF NEW.recorded_by_user_id IS NOT NULL THEN IF NOT EXISTS (SELECT 1 FROM users WHERE id = NEW.recorded_by_user_id
    AND is_active) OR NOT (NEW.recorded_by_user_id IS NOT DISTINCT FROM v_asset.owner_user_id
        OR fn_is_user_affiliated_with_institution(NEW.recorded_by_user_id, v_asset.owner_institution_id)) THEN RAISE EXCEPTION
            'Değerlemeyi kaydeden kullanıcı varlığın sahibi veya sahibi kuruma bağlı olmalıdır! user_id: %',
            NEW.recorded_by_user_id; END IF; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- EN SON DEĞERLEME, fixed_assets.current_book_value'ya yansır
CREATE OR REPLACE FUNCTION fn_sync_fixed_asset_book_value() RETURNS TRIGGER AS $$ DECLARE
    v_latest_date DATE; BEGIN SELECT MAX(valuation_date) INTO v_latest_date
    FROM fixed_asset_valuations WHERE fixed_asset_id = NEW.fixed_asset_id;
    IF NEW.valuation_date >= v_latest_date THEN UPDATE fixed_assets
        SET current_book_value = NEW.valuation_amount, updated_at = CURRENT_TIMESTAMP
        WHERE id = NEW.fixed_asset_id; END IF; RETURN NULL; END; $$ LANGUAGE plpgsql;

-- Değerleme kayıtları değiştirilemez
CREATE OR REPLACE FUNCTION fn_guard_fixed_asset_valuation() RETURNS TRIGGER AS $$ BEGIN RAISE EXCEPTION
    'Değerleme kayıtları değiştirilemez veya silinemez; düzeltme yeni bir değerleme ile yapılır! id: %',
    OLD.id; END; $$ LANGUAGE plpgsql;

-- Elden çıkarılmış varlık yeniden aktifleştirilemez ve değiştirilemez
CREATE OR REPLACE FUNCTION fn_guard_disposed_fixed_asset() RETURNS TRIGGER AS $$ BEGIN
    RAISE EXCEPTION 'Elden çıkarılmış varlık değiştirilemez! fixed_asset_id: %', OLD.id; END; $$ LANGUAGE plpgsql;

COMMIT;