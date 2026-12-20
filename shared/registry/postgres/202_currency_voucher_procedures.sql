-- ============================================================================
-- 202_currency_voucher_procedures.sql
-- Döviz dönüşüm gerçekleştirme, kupon kullanma, işlem komisyonu uygulama.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Teklifi gerçekleştir: kullanıcı cüzdanı <-> platform döviz havuzu (iki ayrı işlem)
CREATE OR REPLACE PROCEDURE sp_execute_wallet_currency_swap( p_conversion_id UUID, p_user_id INTEGER,
    p_fx_pool_institution_id INTEGER ) LANGUAGE plpgsql AS $$ DECLARE
    c_conv_quote     CONSTANT SMALLINT := 0; c_conv_completed CONSTANT SMALLINT := 1; c_tx_conv_debit SMALLINT := 12;
    c_tx_conv_credit SMALLINT := 13;  v_cc currency_conversions%ROWTYPE; v_pool_from UUID; v_pool_to UUID;
    v_deb_id UUID; v_deb_at TIMESTAMP WITH TIME ZONE; v_cre_id UUID; v_cre_at TIMESTAMP WITH TIME ZONE; BEGIN
    SELECT * INTO v_cc FROM currency_conversions WHERE id = p_conversion_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Dönüşüm teklifi bulunamadı: %', p_conversion_id; END IF;
    IF v_cc.user_id <> p_user_id THEN RAISE EXCEPTION 'Teklif bu kullanıcıya ait değil!'; END IF;
    IF v_cc.conversion_status <> c_conv_quote THEN
        RAISE EXCEPTION 'Teklif işlenebilir durumda değil (durum: %)', v_cc.conversion_status; END IF;
    IF v_cc.quote_expires_at < CURRENT_TIMESTAMP THEN
        RAISE EXCEPTION 'Teklifin süresi dolmuş, yeni teklif alın. (bitiş: %)', v_cc.quote_expires_at; END IF;
    SELECT id INTO v_pool_from FROM wallets
    WHERE institution_id = p_fx_pool_institution_id AND currency = v_cc.from_currency AND wallet_status <> 2;
    IF NOT FOUND THEN RAISE EXCEPTION 'Döviz havuzunda % cüzdanı yok', v_cc.from_currency; END IF;
    SELECT id INTO v_pool_to FROM wallets
    WHERE institution_id = p_fx_pool_institution_id AND currency = v_cc.to_currency AND wallet_status <> 2;
    IF NOT FOUND THEN RAISE EXCEPTION 'Döviz havuzunda % cüzdanı yok', v_cc.to_currency; END IF;
    SELECT o_transaction_id, o_created_at INTO v_deb_id, v_deb_at
    FROM fn_wallet_post_transfer(v_cc.from_wallet_id, v_pool_from, p_user_id,
        v_cc.from_amount + v_cc.fee_amount, v_cc.from_currency, c_tx_conv_debit,
        jsonb_build_object('conversion_id', v_cc.id, 'leg', 0));
    SELECT o_transaction_id, o_created_at INTO v_cre_id, v_cre_at
    FROM fn_wallet_post_transfer(v_pool_to, v_cc.to_wallet_id, p_user_id,
         v_cc.to_amount, v_cc.to_currency, c_tx_conv_credit, jsonb_build_object('conversion_id', v_cc.id, 'leg', 1));
    UPDATE currency_conversions SET conversion_status = c_conv_completed,
        debit_transaction_id = v_deb_id, debit_transaction_created_at = v_deb_at,
        credit_transaction_id = v_cre_id, credit_transaction_created_at = v_cre_at,
        completed_at = CURRENT_TIMESTAMP WHERE id = p_conversion_id; END; $$;

-- KUPON KULLANIMI
CREATE OR REPLACE PROCEDURE sp_redeem_voucher( p_user_id   INTEGER, p_hash_code VARCHAR(64)) LANGUAGE plpgsql AS $$ DECLARE
    c_batch_approved  CONSTANT SMALLINT := 1;  c_wallet_user CONSTANT SMALLINT := 0;
    c_tx_voucher_load CONSTANT SMALLINT := 1; v_v vouchers%ROWTYPE; v_batch_status SMALLINT; v_wallet UUID;
    v_tx_id UUID; v_tx_at TIMESTAMP WITH TIME ZONE; BEGIN
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_user_id AND is_active) THEN
        RAISE EXCEPTION 'Kullanıcı bulunamadı veya aktif değil: %', p_user_id; END IF;
    SELECT * INTO v_v FROM vouchers WHERE hash_code = p_hash_code FOR UPDATE;
    IF NOT FOUND OR v_v.is_used OR v_v.is_cancelled OR v_v.expiry_date <= CURRENT_TIMESTAMP THEN
        RAISE EXCEPTION 'Geçersiz, kullanılmış veya süresi dolmuş kupon kodu!'; END IF;
    SELECT batch_status INTO v_batch_status FROM voucher_batches WHERE id = v_v.batch_id;
    IF v_batch_status IS DISTINCT FROM c_batch_approved THEN
        RAISE EXCEPTION 'Geçersiz, kullanılmış veya süresi dolmuş kupon kodu!'; END IF;
    v_wallet := fn_get_or_create_user_wallet(p_user_id, c_wallet_user, v_v.currency);
    SELECT o_transaction_id, o_created_at INTO v_tx_id, v_tx_at
    FROM fn_wallet_post_transfer(NULL, v_wallet, p_user_id, v_v.amount, v_v.currency, c_tx_voucher_load,
        jsonb_build_object('voucher_id', v_v.id, 'batch_id', v_v.batch_id)); UPDATE vouchers
    SET is_used = true, used_by_user_id = p_user_id, used_at = CURRENT_TIMESTAMP,
        redeemed_transaction_id = v_tx_id, redeemed_transaction_created_at = v_tx_at WHERE id = v_v.id; END; $$;

-- İŞLEM KOMİSYONU
CREATE OR REPLACE PROCEDURE sp_apply_transaction_commission(p_transaction_id UUID, p_transaction_created_at TIMESTAMP WITH TIME ZONE,
    p_category_code SMALLINT, p_base_amount NUMERIC(18, 8), p_currency SMALLINT,
    p_commission_pool_wallet_id UUID, p_user_id INTEGER DEFAULT NULL, p_worker_user_id INTEGER DEFAULT NULL,
    p_institution_id INTEGER DEFAULT NULL )
    LANGUAGE plpgsql AS $$ DECLARE c_wallet_user CONSTANT SMALLINT := 0; c_wallet_worker CONSTANT SMALLINT := 2;
    c_wallet_active CONSTANT SMALLINT := 0; c_tx_commission CONSTANT SMALLINT := 19;
    v_parent_currency SMALLINT; v_initiated_by INTEGER; v_decimals SMALLINT; v_cur_ok BOOLEAN; v_pool_currency SMALLINT;
    v_pool_status SMALLINT; v_pool_inst INTEGER; r_rule RECORD; v_amount NUMERIC(18, 8); v_owner_user INTEGER;
    v_owner_inst  INTEGER; v_payer_wallet UUID; v_tx_id UUID; v_tx_at TIMESTAMP WITH TIME ZONE; BEGIN
    IF p_base_amount IS NULL OR p_base_amount <= 0 THEN RAISE EXCEPTION 'Komisyon tabanı sıfırdan büyük olmalıdır!'; END IF;
    SELECT currency, initiated_by_user_id INTO v_parent_currency, v_initiated_by FROM transactions
    WHERE id = p_transaction_id AND created_at = p_transaction_created_at; IF NOT FOUND THEN
        RAISE EXCEPTION 'Üst işlem bulunamadı: %', p_transaction_id; END IF; IF v_parent_currency <> p_currency THEN
        RAISE EXCEPTION 'Komisyon para birimi üst işlemle uyuşmuyor (işlem: %, istenen: %)', v_parent_currency, p_currency; END IF;
    IF EXISTS (SELECT 1 FROM transaction_commissions
               WHERE transaction_id = p_transaction_id AND transaction_created_at = p_transaction_created_at) THEN
        RAISE EXCEPTION 'Bu işlem için komisyon zaten uygulanmış: %', p_transaction_id; END IF;
    SELECT decimal_places, (is_active AND wallet_columns_provisioned) INTO v_decimals, v_cur_ok
    FROM supported_currencies WHERE currency_code = p_currency;
    IF NOT FOUND OR NOT v_cur_ok THEN RAISE EXCEPTION 'Para birimi desteklenmiyor: %', p_currency; END IF;
    SELECT currency, wallet_status, institution_id INTO v_pool_currency, v_pool_status, v_pool_inst
    FROM wallets WHERE id = p_commission_pool_wallet_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Komisyon havuzu cüzdanı bulunamadı: %', p_commission_pool_wallet_id; END IF;
    IF v_pool_inst IS NULL OR v_pool_currency <> p_currency OR v_pool_status <> c_wallet_active THEN
        RAISE EXCEPTION 'Komisyon havuzu aktif bir kurum cüzdanı ve % para biriminde olmalı: %', p_currency, p_commission_pool_wallet_id;
    END IF; FOR r_rule IN SELECT * FROM commission_rules WHERE (category_code IS NULL OR category_code = p_category_code)
        AND is_active AND CURRENT_TIMESTAMP >= effective_from AND (effective_until IS NULL OR CURRENT_TIMESTAMP < effective_until)
        ORDER BY id LOOP
        IF r_rule.currency IS NOT NULL AND r_rule.currency <> p_currency THEN CONTINUE; END IF;
        v_amount := CASE r_rule.commission_type WHEN 0 THEN p_base_amount * r_rule.commission_value
        WHEN 1 THEN r_rule.commission_value END;
        IF r_rule.min_commission_amount IS NOT NULL THEN v_amount := GREATEST(v_amount, r_rule.min_commission_amount); END IF;
        IF r_rule.max_commission_amount IS NOT NULL THEN v_amount := LEAST(v_amount, r_rule.max_commission_amount);
        END IF; v_amount := ROUND(v_amount, v_decimals); IF v_amount <= 0 THEN CONTINUE; END IF;
        IF r_rule.actor_type NOT IN (0, 1, 2) THEN
            RAISE EXCEPTION 'Bilinmeyen komisyon aktör türü: % (kural: %)', r_rule.actor_type, r_rule.id; END IF;
        v_owner_user := CASE r_rule.actor_type WHEN 0 THEN p_user_id WHEN 1 THEN p_worker_user_id END;
        v_owner_inst := CASE r_rule.actor_type WHEN 2 THEN p_institution_id END;
        IF (r_rule.actor_type IN (0, 1) AND v_owner_user IS NULL) OR (r_rule.actor_type = 2 AND v_owner_inst IS NULL) THEN CONTINUE; END IF;
        IF r_rule.actor_type = 2 THEN SELECT id INTO v_payer_wallet FROM wallets
            WHERE institution_id = v_owner_inst AND currency = p_currency AND wallet_status <> 2; ELSE
            SELECT id INTO v_payer_wallet FROM wallets WHERE user_id = v_owner_user AND currency = p_currency AND wallet_status <> 2
              AND wallet_type = CASE r_rule.actor_type WHEN 0 THEN c_wallet_user ELSE c_wallet_worker END; END IF;
        IF NOT FOUND THEN RAISE EXCEPTION 'Komisyon kesilecek cüzdan bulunamadı (aktör türü: %, sahip: %, para birimi: %)',
                r_rule.actor_type, COALESCE(v_owner_user, v_owner_inst), p_currency; END IF;
        IF v_payer_wallet = p_commission_pool_wallet_id THEN CONTINUE; END IF;
        SELECT o_transaction_id, o_created_at INTO v_tx_id, v_tx_at FROM fn_wallet_post_transfer(
            v_payer_wallet, p_commission_pool_wallet_id, v_initiated_by, v_amount, p_currency, c_tx_commission,
            jsonb_build_object('parent_transaction_id', p_transaction_id, 'commission_rule_id', r_rule.id));
        INSERT INTO transaction_commissions ( transaction_id, transaction_created_at, commission_rule_id,
            charged_actor_type, charged_user_id, charged_institution_id, amount, currency, system_wallet_id ) VALUES (
            p_transaction_id, p_transaction_created_at, r_rule.id, r_rule.actor_type, v_owner_user, v_owner_inst,
            v_amount, p_currency, p_commission_pool_wallet_id); END LOOP; END; $$;

COMMIT;