-- ============================================================================
-- 102_wallet_transaction_functions.sql
-- Cüzdan açma/getirme ve cüzdanlar arası transfer fonksiyonları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Kullanıcı cüzdanını getirir; yoksa açar (para birimi doğrulaması ile)
CREATE OR REPLACE FUNCTION fn_get_or_create_user_wallet(
    p_user_id INTEGER,
    p_wallet_type SMALLINT,
    p_currency SMALLINT
) RETURNS UUID AS $$
DECLARE
    c_wallet_active        CONSTANT SMALLINT := 0;
    c_wallet_type_user     CONSTANT SMALLINT := 0;
    c_wallet_type_worker   CONSTANT SMALLINT := 2;
    v_id UUID;
    v_status SMALLINT;
    v_cur_active BOOLEAN;
    v_cur_prov BOOLEAN;
BEGIN
    -- 1) WORKER cüzdanı için workers kaydı zorunlu
    IF p_wallet_type = c_wallet_type_worker THEN
        IF NOT EXISTS (SELECT 1 FROM workers WHERE user_id = p_user_id) THEN
            RAISE EXCEPTION 'WORKER cüzdanı için workers kaydı gerekli (user_id: %)', p_user_id
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;

    -- 2) USER cüzdanı için B1 doğrulaması zorunlu (istisna yok)
    IF p_wallet_type = c_wallet_type_user THEN
        IF NOT EXISTS (
            SELECT 1 FROM user_verification_levels
             WHERE user_id = p_user_id AND verification_level = 2 AND level_status = 0
               AND (valid_until IS NULL OR valid_until > CURRENT_TIMESTAMP)
        ) THEN
            RAISE EXCEPTION 'USER cüzdanı açmak için B1 (kimlik) doğrulaması gerekli (user_id: %)', p_user_id
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;

    -- 3) Mevcut cüzdan var mı?
    SELECT id, wallet_status INTO v_id, v_status
      FROM wallets
     WHERE user_id = p_user_id
       AND wallet_type = p_wallet_type
       AND currency = p_currency
       AND wallet_status <> 2;
    IF FOUND THEN
        IF v_status <> c_wallet_active THEN
            RAISE EXCEPTION 'Cüzdan aktif değil (id: %, durum: %)', v_id, v_status;
        END IF;
        RETURN v_id;
    END IF;

    -- 4) Para birimi destekleniyor mu?
    SELECT is_active, wallet_columns_provisioned INTO v_cur_active, v_cur_prov
      FROM supported_currencies
     WHERE currency_code = p_currency;
    IF NOT FOUND OR NOT v_cur_active OR NOT v_cur_prov THEN
        RAISE EXCEPTION 'Para birimi desteklenmiyor veya cüzdan hazır değil: %', p_currency;
    END IF;

    -- 5) Kullanıcı aktif mi?
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_user_id AND is_active) THEN
        RAISE EXCEPTION 'Kullanıcı bulunamadı veya aktif değil: %', p_user_id;
    END IF;

    -- 6) INSERT (idempotent yarış güvenli)
    INSERT INTO wallets (wallet_type, user_id, wallet_number, currency)
    VALUES (
        p_wallet_type,
        p_user_id,
        'W-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 18)),
        p_currency
    )
    ON CONFLICT (user_id, wallet_type, currency)
       WHERE user_id IS NOT NULL AND wallet_status <> 2
    DO NOTHING
    RETURNING id INTO v_id;

    IF v_id IS NULL THEN
        SELECT id INTO v_id
          FROM wallets
         WHERE user_id = p_user_id
           AND wallet_type = p_wallet_type
           AND currency = p_currency
           AND wallet_status <> 2;
    END IF;

    RETURN v_id;
END;
$$ LANGUAGE plpgsql;

-- WORKER cüzdanı için workers kaydı zorunlu
CREATE OR REPLACE FUNCTION fn_trg_validate_wallet_owner() RETURNS TRIGGER AS $$
DECLARE
    c_wallet_type_worker CONSTANT SMALLINT := 2;
BEGIN
    IF NEW.wallet_type = c_wallet_type_worker THEN
        IF NEW.user_id IS NULL THEN
            RAISE EXCEPTION 'WORKER cüzdanı için user_id zorunlu'
                USING ERRCODE = 'check_violation';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM workers WHERE user_id = NEW.user_id) THEN
            RAISE EXCEPTION 'WORKER cüzdanı için workers kaydı gerekli (user_id: %)', NEW.user_id
                USING ERRCODE = 'check_violation';
        END IF;
        -- İsteğe bağlı: sadece onaylı worker'lar
        -- IF NOT EXISTS (SELECT 1 FROM workers WHERE user_id = NEW.user_id AND is_verified) THEN
        --     RAISE EXCEPTION 'WORKER cüzdanı için doğrulanmış workers kaydı gerekli (user_id: %)', NEW.user_id;
        -- END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Cüzdanlar arası transfer: işlem kaydı + iki tarafın bakiyesi. Bakiyeyi değiştiren TEK yer.
-- Gönderen NULL = dış yükleme (kupon vb.), alıcı NULL = dışarı çıkış
CREATE OR REPLACE FUNCTION fn_wallet_post_transfer( p_sender_wallet_id UUID, p_receiver_wallet_id UUID,
    p_initiated_by_user_id INTEGER, p_amount NUMERIC(18,8), p_currency SMALLINT, p_tx_type SMALLINT, p_metadata JSONB DEFAULT NULL,
    OUT o_transaction_id UUID, OUT o_created_at TIMESTAMP WITH TIME ZONE) AS $$ DECLARE
    c_wallet_external CONSTANT SMALLINT := NULL; c_wallet_active   CONSTANT SMALLINT := 0;
    c_tx_status_completed CONSTANT SMALLINT := 1; v_s_type SMALLINT := c_wallet_external;
    v_r_type SMALLINT := c_wallet_external; v_decimals SMALLINT; v_status SMALLINT; v_cur SMALLINT; v_rows INTEGER;
    v_balance    NUMERIC(18,8); v_holds      NUMERIC(18,8); v_available  NUMERIC(18,8); BEGIN
    IF p_amount IS NULL OR p_amount <= 0 THEN RAISE EXCEPTION 'Transfer tutarı sıfırdan büyük olmalıdır!'; END IF;
    IF p_sender_wallet_id IS NULL AND p_receiver_wallet_id IS NULL THEN
        RAISE EXCEPTION 'Gönderen ve alıcı cüzdandan en az biri dolu olmalıdır!'; END IF;
    v_decimals := fn_assert_valid_currency(p_currency); IF p_amount <> ROUND(p_amount, v_decimals) THEN
        RAISE EXCEPTION 'Tutar para biriminin ondalık hassasiyetini aşıyor (% hane): %', v_decimals, p_amount; END IF;
    PERFORM 1 FROM wallets WHERE id IN (p_sender_wallet_id, p_receiver_wallet_id) ORDER BY id FOR UPDATE;
    IF p_sender_wallet_id IS NOT NULL THEN SELECT wallet_type, wallet_status, currency, balance
        INTO v_s_type, v_status, v_cur, v_balance FROM wallets WHERE id = p_sender_wallet_id;
        IF NOT FOUND THEN RAISE EXCEPTION 'Gönderen cüzdan bulunamadı: %', p_sender_wallet_id; END IF;
        IF v_status <> c_wallet_active THEN RAISE EXCEPTION 'Gönderen cüzdan aktif değil: %', p_sender_wallet_id; END IF;
        IF v_cur <> p_currency THEN RAISE EXCEPTION 'Gönderen cüzdan para birimi uyuşmuyor: %', p_sender_wallet_id; END IF;
        SELECT COALESCE(SUM(amount), 0) INTO v_holds FROM wallet_holds WHERE wallet_id = p_sender_wallet_id
           AND wallet_hold_status = 0; v_available := v_balance - v_holds; IF v_available < p_amount THEN RAISE EXCEPTION
                'Yetersiz kullanılabilir bakiye (cüzdan: %, bakiye: %, bloke: %, kullanılabilir: %, istenen: %)',
                p_sender_wallet_id, v_balance, v_holds, v_available, p_amount; END IF;
        UPDATE wallets SET balance = balance - p_amount, updated_at = CURRENT_TIMESTAMP WHERE id = p_sender_wallet_id
           AND balance >= p_amount; GET DIAGNOSTICS v_rows = ROW_COUNT; IF v_rows = 0 THEN
            RAISE EXCEPTION 'Gönderen cüzdanda yetersiz bakiye (cüzdan: %, tutar: %)',
                p_sender_wallet_id, p_amount; END IF; END IF;
    IF p_receiver_wallet_id IS NOT NULL THEN SELECT wallet_type, wallet_status, currency INTO v_r_type, v_status, v_cur
        FROM wallets WHERE id = p_receiver_wallet_id; IF NOT FOUND THEN
            RAISE EXCEPTION 'Alıcı cüzdan bulunamadı: %', p_receiver_wallet_id; END IF;
        IF v_status <> c_wallet_active THEN RAISE EXCEPTION 'Alıcı cüzdan aktif değil: %', p_receiver_wallet_id; END IF;
        IF v_cur <> p_currency THEN RAISE EXCEPTION 'Alıcı cüzdan para birimi uyuşmuyor: %', p_receiver_wallet_id; END IF;
        UPDATE wallets SET balance = balance + p_amount, updated_at = CURRENT_TIMESTAMP WHERE id = p_receiver_wallet_id; END IF;
    INSERT INTO transactions ( sender_wallet_id, sender_wallet_type, receiver_wallet_id, receiver_wallet_type,
        initiated_by_user_id, amount, currency, tx_type, transaction_status, transaction_metadata ) VALUES (
        p_sender_wallet_id, v_s_type, p_receiver_wallet_id, v_r_type, p_initiated_by_user_id, p_amount, p_currency,
        p_tx_type, c_tx_status_completed, p_metadata )
    RETURNING id, created_at INTO o_transaction_id, o_created_at; END; $$ LANGUAGE plpgsql;

COMMIT;