-- ============================================================================
-- 106_consortium_functions.sql
-- Konsorsiyum kaynak kullanımı doğrulaması ve havuz kapasite güncelleme.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Kaynak kullanımı doğrulaması: B2B anlaşması + havuz + konsorsiyum üyeliği
CREATE OR REPLACE FUNCTION fn_validate_resource_usage() RETURNS TRIGGER AS $$ DECLARE
    v_agr  b2b_corporate_agreements%ROWTYPE; v_pool consortium_resource_pools%ROWTYPE; BEGIN
    IF NEW.consortium_resource_usage_status = 2 THEN RETURN NEW; END IF;
    IF TG_OP = 'UPDATE' AND NEW.consortium_resource_usage_status = OLD.consortium_resource_usage_status
       AND NEW.agreement_id IS NOT DISTINCT FROM OLD.agreement_id AND NEW.pool_id IS NOT DISTINCT FROM OLD.pool_id
       AND NEW.consumer_institution_id = OLD.consumer_institution_id THEN RETURN NEW; END IF;
    IF NEW.agreement_id IS NOT NULL THEN SELECT * INTO v_agr FROM b2b_corporate_agreements WHERE id = NEW.agreement_id;
        IF NOT FOUND THEN RAISE EXCEPTION 'İlişkili B2B anlaşması bulunamadı! agreement_id: %', NEW.agreement_id;
        END IF; IF NOT v_agr.is_active THEN RAISE EXCEPTION 'İşlem engellendi: B2B anlaşması pasif! agreement_id: %', NEW.agreement_id;
        END IF; IF CURRENT_TIMESTAMP < v_agr.valid_from OR CURRENT_TIMESTAMP > v_agr.valid_until THEN
        RAISE EXCEPTION 'İşlem engellendi: B2B anlaşması geçerlilik aralığı dışında! (% - %)', v_agr.valid_from, v_agr.valid_until;
        END IF; IF v_agr.buyer_institution_id <> NEW.consumer_institution_id THEN
            RAISE EXCEPTION 'Kullanımı yapan kurum anlaşmanın alıcı tarafı değil! (kurum: %, alıcı: %)',
                NEW.consumer_institution_id, v_agr.buyer_institution_id; END IF; END IF;
    IF NEW.pool_id IS NOT NULL THEN SELECT * INTO v_pool FROM consortium_resource_pools WHERE id = NEW.pool_id;
        IF NOT FOUND THEN RAISE EXCEPTION 'Kaynak havuzu bulunamadı! pool_id: %', NEW.pool_id;
        END IF; IF NOT v_pool.is_active THEN RAISE EXCEPTION 'Kaynak havuzu pasif! pool_id: %', NEW.pool_id;
        END IF; IF v_pool.currency IS NOT NULL AND v_pool.currency IS DISTINCT FROM NEW.currency THEN
            RAISE EXCEPTION 'Kullanım para birimi havuzun para biriminden farklı (havuz: %, kayıt: %)',
            v_pool.currency, NEW.currency; END IF;
        IF NOT EXISTS ( SELECT 1 FROM consortium_members WHERE consortium_id = v_pool.consortium_id
              AND institution_id = NEW.consumer_institution_id AND is_active ) THEN
            RAISE EXCEPTION 'Kurum havuzun konsorsiyumunda aktif üye değil! (kurum: %, konsorsiyum: %)',
                NEW.consumer_institution_id, v_pool.consortium_id; END IF;
        IF NEW.agreement_id IS NOT NULL AND v_agr.seller_institution_id <> v_pool.provider_institution_id THEN
            RAISE EXCEPTION 'Anlaşmanın satıcısı havuz sağlayıcısı değil! (satıcı: %, sağlayıcı: %)',
            v_agr.seller_institution_id, v_pool.provider_institution_id; END IF; END IF;
    RETURN NEW; END; $$ LANGUAGE plpgsql;

-- Havuz kapasitesi: sadece ONAYLI (1) kullanımlar kapasite tutar
CREATE OR REPLACE FUNCTION fn_update_resource_pool_capacity() RETURNS TRIGGER AS $$ DECLARE
    v_old_pool UUID; v_old_amt  DECIMAL(18,8); v_new_pool UUID; v_new_amt DECIMAL(18,8);
    v_delta DECIMAL(18,8); v_rows INTEGER; BEGIN IF TG_OP IN ('UPDATE', 'DELETE')
       AND OLD.pool_id IS NOT NULL AND OLD.consortium_resource_usage_status = 1 THEN
        v_old_pool := OLD.pool_id; v_old_amt  := OLD.requested_amount; END IF;
    IF TG_OP IN ('INSERT', 'UPDATE') AND NEW.pool_id IS NOT NULL AND NEW.consortium_resource_usage_status = 1 THEN
        v_new_pool := NEW.pool_id; v_new_amt  := NEW.requested_amount; END IF;
    IF v_old_pool IS NOT NULL AND v_old_pool IS DISTINCT FROM v_new_pool THEN
        UPDATE consortium_resource_pools SET available_capacity = LEAST(total_capacity, available_capacity + v_old_amt),
            updated_at = CURRENT_TIMESTAMP WHERE id = v_old_pool; v_old_amt := 0; END IF;
    IF v_new_pool IS NOT NULL THEN v_delta := v_new_amt - COALESCE(v_old_amt, 0);
        IF v_delta > 0 THEN UPDATE consortium_resource_pools SET available_capacity = available_capacity - v_delta,
                updated_at = CURRENT_TIMESTAMP WHERE id = v_new_pool AND available_capacity >= v_delta;
            GET DIAGNOSTICS v_rows = ROW_COUNT; IF v_rows = 0 THEN
                RAISE EXCEPTION 'Havuzda yeterli kapasite yok! pool_id: %, istenen: %', v_new_pool, v_delta; END IF;
        ELSIF v_delta < 0 THEN UPDATE consortium_resource_pools
            SET available_capacity = LEAST(total_capacity, available_capacity - v_delta), updated_at = CURRENT_TIMESTAMP
            WHERE id = v_new_pool; END IF; END IF; RETURN NULL; END; $$ LANGUAGE plpgsql;

COMMIT;