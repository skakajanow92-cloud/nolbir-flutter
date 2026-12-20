-- ============================================================================
-- 130_voucher_functions.sql
-- Kupon güvenliği: parti ve kupon değişmezlik korumaları, audit trigger'ları,
-- kupon partisi oluşturma yetkisi sorgusu.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- KUPON PARTİSİ GÜVENLİK TRIGGER'I
CREATE OR REPLACE FUNCTION fn_guard_voucher_batch_change() RETURNS TRIGGER AS $$ DECLARE v_is_partner BOOLEAN;
    v_has_finance_license BOOLEAN; BEGIN
    IF TG_OP = 'INSERT' THEN
        SELECT EXISTS( SELECT 1 FROM institution_shareholders WHERE institution_id = NEW.issuer_institution_id
            AND user_id = NEW.created_by_user_id AND is_active ) INTO v_is_partner;
        IF NOT v_is_partner THEN RAISE EXCEPTION 'Kupon partisi oluşturma yetkisi yok: kullanıcı % kurumun (%) aktif ortağı değil.'
            'Sadece finans şirketi yetkili çalışanları/ortakları kupon oluşturabilir.',
            NEW.created_by_user_id, NEW.issuer_institution_id;  END IF;
        SELECT EXISTS( SELECT 1 FROM institution_licenses WHERE institution_id = NEW.issuer_institution_id
            AND license_type IN (11, 17, 1) AND license_status = 0 AND valid_from <= CURRENT_DATE
            AND (valid_until IS NULL OR valid_until >= CURRENT_DATE) ) INTO v_has_finance_license;
        IF NOT v_has_finance_license THEN RAISE EXCEPTION
            'Kupon partisi oluşturma yetkisi yok: kurumun (%) finans/kupon lisansı yok.', NEW.issuer_institution_id; END IF;
        IF NOT EXISTS( SELECT 1 FROM real_world_accounts WHERE id = NEW.reserve_real_world_account_id
            AND owner_institution_id = NEW.issuer_institution_id AND account_role = 1 AND is_active AND verification_status = 1
            AND currency = NEW.currency ) THEN RAISE EXCEPTION
                'Kupon partisi: reserve hesabı bu kuruma ait, PLATFORM_RESERVE rolünde, aktif, '
                'doğrulanmış ve aynı para biriminde olmalıdır.'; END IF; RETURN NEW; END IF;
    IF TG_OP = 'UPDATE' THEN IF OLD.batch_status >= 1 THEN
            IF (NEW.batch_status IS DISTINCT FROM OLD.batch_status)
               OR (NEW.approved_by_user_id IS DISTINCT FROM OLD.approved_by_user_id)
               OR (NEW.created_by_user_id IS DISTINCT FROM OLD.created_by_user_id)
               OR (NEW.issuer_institution_id IS DISTINCT FROM OLD.issuer_institution_id)
               OR (NEW.reserve_real_world_account_id IS DISTINCT FROM OLD.reserve_real_world_account_id)
               OR (NEW.voucher_count IS DISTINCT FROM OLD.voucher_count)
               OR (NEW.total_amount IS DISTINCT FROM OLD.total_amount)
               OR (NEW.currency IS DISTINCT FROM OLD.currency)
               OR (NEW.created_at IS DISTINCT FROM OLD.created_at) THEN
                RAISE EXCEPTION 'Onaylı kupon partisi (%) değiştirilemez. Sadece PDF alanları güncellenebilir.', OLD.id;
            END IF; RETURN NEW; END IF;
        IF OLD.batch_status = 0 AND NEW.batch_status = 1 THEN
            IF NEW.approved_by_user_id IS NULL THEN RAISE EXCEPTION 'Onay için approved_by_user_id zorunludur.'; END IF;
            IF NEW.approved_by_user_id = OLD.created_by_user_id THEN RAISE EXCEPTION
                'İki kişi kuralı: partiyi oluşturan kişi (%) onaylayamaz.', OLD.created_by_user_id; END IF;
            SELECT EXISTS( SELECT 1 FROM institution_shareholders WHERE institution_id = OLD.issuer_institution_id
                AND user_id = NEW.approved_by_user_id AND is_active) INTO v_is_partner;
            IF NOT v_is_partner THEN RAISE EXCEPTION
                    'Kupon partisi onaylama yetkisi yok: kullanıcı (%) kurumun (%) aktif ortağı değil. '
                    'Sadece finans şirketi yetkili çalışanları/ortakları onaylayabilir.',
                    NEW.approved_by_user_id, OLD.issuer_institution_id; END IF;
            RETURN NEW; END IF;
        IF OLD.batch_status = 0 AND NEW.batch_status IN (2, 3) THEN
            IF NEW.approved_by_user_id IS NOT NULL THEN SELECT EXISTS( SELECT 1 FROM institution_shareholders
                WHERE institution_id = OLD.issuer_institution_id AND user_id = NEW.approved_by_user_id AND is_active
                ) INTO v_is_partner; IF NOT v_is_partner THEN RAISE EXCEPTION
                    'Kupon partisi iptal yetkisi yok: kullanıcı (%) kurumun (%) aktif ortağı değil.',
                    NEW.approved_by_user_id, OLD.issuer_institution_id; END IF; END IF; RETURN NEW; END IF;
        RETURN NEW; END IF;
    IF TG_OP = 'DELETE' THEN RAISE EXCEPTION 'Kupon partisi silinemez (id=%). İptal için batch_status = 3 kullanın.',
        OLD.id; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- KUPON GÜVENLİK TRIGGER'I
CREATE OR REPLACE FUNCTION fn_guard_voucher_change() RETURNS TRIGGER AS $$ DECLARE v_batch_status SMALLINT; BEGIN
    IF TG_OP = 'INSERT' THEN
        SELECT batch_status INTO v_batch_status FROM voucher_batches WHERE id = NEW.batch_id;
        IF NOT FOUND THEN RAISE EXCEPTION 'Kupon: batch bulunamadı (batch_id=%).', NEW.batch_id; END IF;
        IF v_batch_status <> 1 THEN RAISE EXCEPTION 'Kupon eklenemez: batch (%) onaylı değil (durum=%). Önce onaylayın.',
            NEW.batch_id, v_batch_status; END IF;
        IF NOT EXISTS( SELECT 1 FROM voucher_batches WHERE id = NEW.batch_id
            AND issuer_institution_id = NEW.issuer_institution_id AND currency = NEW.currency ) THEN RAISE EXCEPTION
            'Kupon: batch (%) ile issuer_institution_id/currency uyuşmuyor.', NEW.batch_id; END IF; RETURN NEW; END IF;
    IF TG_OP = 'UPDATE' THEN
        IF OLD.is_used = true OR OLD.is_cancelled = true THEN IF (NEW.hash_code IS DISTINCT FROM OLD.hash_code)
            OR (NEW.batch_id IS DISTINCT FROM OLD.batch_id)
            OR (NEW.issuer_institution_id IS DISTINCT FROM OLD.issuer_institution_id)
            OR (NEW.created_by_user_id IS DISTINCT FROM OLD.created_by_user_id) OR (NEW.amount IS DISTINCT FROM OLD.amount)
            OR (NEW.currency IS DISTINCT FROM OLD.currency) OR (NEW.expiry_date IS DISTINCT FROM OLD.expiry_date)
            OR (NEW.created_at IS DISTINCT FROM OLD.created_at) THEN RAISE EXCEPTION
            'Kullanılmış/iptal edilmiş kupon (%) değiştirilemez.', OLD.id; END IF; END IF; RETURN NEW; END IF;
    IF TG_OP = 'DELETE' THEN RAISE EXCEPTION 'Kupon silinemez (id=%). İptal için is_cancelled = true kullanın.', OLD.id;
    END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- KUPON AUDIT TRIGGER'I
CREATE OR REPLACE FUNCTION fn_audit_voucher_batch() RETURNS TRIGGER AS $$ DECLARE v_actor_institution_id INTEGER; BEGIN
    IF TG_OP = 'INSERT' THEN INSERT INTO voucher_audit_log (
        batch_id, action_type, actor_user_id, actor_institution_id, amount, currency, details ) VALUES (
            NEW.id, 0, NEW.created_by_user_id, NEW.issuer_institution_id, NEW.total_amount, NEW.currency,
            jsonb_build_object('voucher_count', NEW.voucher_count,'reserve_real_world_account_id',
            NEW.reserve_real_world_account_id) ); RETURN NEW; END IF;
    IF TG_OP = 'UPDATE' THEN
        IF OLD.batch_status = 0 AND NEW.batch_status = 1 THEN INSERT INTO voucher_audit_log (
            batch_id, action_type, actor_user_id, actor_institution_id, amount, currency, details) VALUES (
            NEW.id, 1, NEW.approved_by_user_id, NEW.issuer_institution_id, NEW.total_amount, NEW.currency,
            jsonb_build_object( 'voucher_count', NEW.voucher_count, 'created_by_user_id', NEW.created_by_user_id,
            'approved_by_user_id', NEW.approved_by_user_id) ); END IF;
        IF OLD.batch_status = 0 AND NEW.batch_status IN (2, 3) THEN INSERT INTO voucher_audit_log (
            batch_id, action_type, actor_user_id, actor_institution_id, amount, currency, details ) VALUES (
                NEW.id, CASE NEW.batch_status WHEN 2 THEN 2 ELSE 3 END, NEW.approved_by_user_id, NEW.issuer_institution_id,
                NEW.total_amount, NEW.currency, jsonb_build_object( 'new_status', NEW.batch_status,
                'created_by_user_id', NEW.created_by_user_id ) ); END IF;
        IF OLD.pdf_object_key IS NULL AND NEW.pdf_object_key IS NOT NULL THEN
            INSERT INTO voucher_audit_log ( batch_id, action_type, actor_user_id, actor_institution_id, details
            ) VALUES ( NEW.id, 4, NULL, NEW.issuer_institution_id, jsonb_build_object( 'pdf_object_key', NEW.pdf_object_key,
            'pdf_generated_at', NEW.pdf_generated_at ) ); END IF; RETURN NEW; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- KUPON KULLANIM AUDIT TRIGGER'I
CREATE OR REPLACE FUNCTION fn_audit_voucher_redeem() RETURNS TRIGGER AS $$ BEGIN
    IF OLD.is_used = false AND NEW.is_used = true THEN INSERT INTO voucher_audit_log (
        batch_id, action_type, actor_user_id, actor_institution_id, voucher_id, amount, currency, details
        ) VALUES ( NEW.batch_id, 5, NEW.used_by_user_id, NULL, NEW.id, NEW.amount, NEW.currency, jsonb_build_object(
            'used_at', NEW.used_at, 'redeemed_transaction_id', NEW.redeemed_transaction_id, 'hash_code_prefix',
            SUBSTRING(NEW.hash_code FROM 1 FOR 8) ) ); END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- KUPON PARTİSİ OLUŞTURMA YETKİSİ — SQL FONKSİYONU
CREATE OR REPLACE FUNCTION fn_is_authorized_voucher_batch_creator( p_user_id INTEGER,
    p_institution_id INTEGER ) RETURNS BOOLEAN AS $$ BEGIN
    IF NOT EXISTS ( SELECT 1 FROM institution_licenses WHERE institution_id = p_institution_id
        AND license_type IN (11, 17, 1) AND license_status = 0 AND valid_from <= CURRENT_DATE
        AND (valid_until IS NULL OR valid_until >= CURRENT_DATE) ) THEN RETURN FALSE; END IF;
    IF NOT EXISTS ( SELECT 1 FROM institution_shareholders WHERE institution_id = p_institution_id
        AND user_id = p_user_id AND is_active ) THEN RETURN FALSE; END IF;
    IF NOT EXISTS ( SELECT 1 FROM users WHERE id = p_user_id AND is_active ) THEN RETURN FALSE; END IF;
    IF NOT EXISTS (  SELECT 1 FROM institutions WHERE id = p_institution_id AND is_active ) THEN
        RETURN FALSE; END IF; RETURN TRUE; END; $$ LANGUAGE plpgsql STABLE;
COMMENT ON FUNCTION fn_is_authorized_voucher_batch_creator IS
    'Kupon partisi oluşturma/onay yetkisi: kurumun finans lisansı + kullanıcının aktif ortaklığı.';

COMMIT;