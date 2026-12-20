-- ============================================================================
-- 123_currency_functions.sql
-- Döviz kuru ayağı, çapraz kur çözümleme, kur dönüşüm teklifi.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- B1) Bir yöndeki en güncel kur ayağı
CREATE OR REPLACE FUNCTION fn_fx_leg(p_from SMALLINT, p_to SMALLINT)
RETURNS TABLE (leg_rate NUMERIC(18,8), leg_rate_id BIGINT) AS $$ SELECT x.leg_rate, x.leg_rate_id FROM (
        SELECT r.buy_rate AS leg_rate, r.id AS leg_rate_id, s.priority, 0 AS dir, r.fetched_at
        FROM currency_exchange_rates r JOIN exchange_rate_sources s ON s.id = r.source_id
        WHERE r.base_currency = p_from AND r.target_currency = p_to AND s.is_active
          AND r.fetched_at >= CURRENT_TIMESTAMP - make_interval(secs => s.max_rate_age_seconds)
        UNION ALL SELECT ROUND(1 / r.sell_rate, 8), r.id, s.priority, 1, r.fetched_at FROM currency_exchange_rates r
        JOIN exchange_rate_sources s ON s.id = r.source_id
        WHERE r.base_currency = p_to AND r.target_currency = p_from AND s.is_active
          AND r.fetched_at >= CURRENT_TIMESTAMP - make_interval(secs => s.max_rate_age_seconds) ) x
    ORDER BY x.priority, x.dir, x.fetched_at DESC LIMIT 1; $$ LANGUAGE sql STABLE;

-- B2) Doğrudan kur, yoksa ara para birimi (pivot) üzerinden çapraz kur
CREATE OR REPLACE FUNCTION fn_resolve_fx_rate(p_from SMALLINT, p_to SMALLINT, p_pivot SMALLINT DEFAULT NULL)
    RETURNS TABLE (applied_rate NUMERIC(18,8), rate_id BIGINT, cross_rate_id BIGINT) AS $$
    DECLARE l1 RECORD; l2 RECORD; BEGIN SELECT * INTO l1 FROM fn_fx_leg(p_from, p_to);
    IF FOUND THEN RETURN QUERY SELECT l1.leg_rate, l1.leg_rate_id, NULL::BIGINT; RETURN;
    END IF; IF p_pivot IS NOT NULL AND p_pivot NOT IN (p_from, p_to) THEN
        SELECT * INTO l1 FROM fn_fx_leg(p_from, p_pivot);
        IF FOUND THEN SELECT * INTO l2 FROM fn_fx_leg(p_pivot, p_to);
            IF FOUND THEN RETURN QUERY SELECT ROUND(l1.leg_rate * l2.leg_rate, 8), l1.leg_rate_id, l2.leg_rate_id;
                RETURN; END IF; END IF; END IF; RETURN; END; $$ LANGUAGE plpgsql STABLE;

-- B3) Teklif oluştur (kur donar, süre sınırlı)
CREATE OR REPLACE FUNCTION fn_quote_currency_conversion( p_user_id INTEGER, p_from_currency SMALLINT, p_to_currency SMALLINT,
    p_amount NUMERIC(18,8), p_pivot_currency SMALLINT DEFAULT NULL, p_quote_ttl_seconds INTEGER DEFAULT 60,
    p_reason SMALLINT DEFAULT 0
    ) RETURNS UUID AS $$ DECLARE c_wallet_user CONSTANT SMALLINT := 0;
    c_conv_quote  CONSTANT SMALLINT := 0;  v_from_dec SMALLINT; v_to_dec SMALLINT; v_ok BOOLEAN;
    v_from_wallet UUID; v_to_wallet UUID; v_rate RECORD; v_to_amount NUMERIC(18,8); v_id UUID; BEGIN
    IF p_amount IS NULL OR p_amount <= 0 THEN RAISE EXCEPTION 'Dönüştürülecek tutar sıfırdan büyük olmalıdır!'; END IF;
    IF p_from_currency = p_to_currency THEN RAISE EXCEPTION 'Kaynak ve hedef para birimi aynı olamaz!'; END IF;
    SELECT decimal_places, (is_active AND wallet_columns_provisioned) INTO v_from_dec, v_ok
    FROM supported_currencies WHERE currency_code = p_from_currency;
    IF NOT FOUND OR NOT v_ok THEN RAISE EXCEPTION 'Kaynak para birimi desteklenmiyor: %', p_from_currency; END IF;
    SELECT decimal_places, (is_active AND wallet_columns_provisioned) INTO v_to_dec, v_ok
    FROM supported_currencies WHERE currency_code = p_to_currency;
    IF NOT FOUND OR NOT v_ok THEN RAISE EXCEPTION 'Hedef para birimi desteklenmiyor: %', p_to_currency; END IF;
    IF p_amount <> ROUND(p_amount, v_from_dec) THEN
        RAISE EXCEPTION 'Tutar para biriminin ondalık hassasiyetini aşıyor (% hane)', v_from_dec; END IF;
    SELECT id INTO v_from_wallet FROM wallets
    WHERE user_id = p_user_id AND wallet_type = c_wallet_user AND currency = p_from_currency AND wallet_status <> 2;
    IF NOT FOUND THEN RAISE EXCEPTION 'Kaynak cüzdan bulunamadı (kullanıcı: %, para birimi: %)', p_user_id, p_from_currency;
    END IF; v_to_wallet := fn_get_or_create_user_wallet(p_user_id, c_wallet_user, p_to_currency);
    SELECT * INTO v_rate FROM fn_resolve_fx_rate(p_from_currency, p_to_currency, p_pivot_currency);
    IF NOT FOUND THEN RAISE EXCEPTION 'Güncel döviz kuru bulunamadı: % -> %', p_from_currency, p_to_currency; END IF;
    v_to_amount := ROUND(p_amount * v_rate.applied_rate, v_to_dec);
    IF v_to_amount <= 0 THEN RAISE EXCEPTION 'Dönüştürülen tutar sıfıra yuvarlanıyor, tutarı artırın.'; END IF;
    INSERT INTO currency_conversions ( user_id, from_wallet_type, to_wallet_type, from_wallet_id, to_wallet_id,
        from_currency, to_currency, from_amount, to_amount, applied_rate, rate_id, cross_rate_id,
        conversion_reason, conversion_status, quote_expires_at) VALUES (
        p_user_id, c_wallet_user, c_wallet_user, v_from_wallet, v_to_wallet,
        p_from_currency, p_to_currency, p_amount, v_to_amount, v_rate.applied_rate, v_rate.rate_id, v_rate.cross_rate_id,
        p_reason, c_conv_quote, CURRENT_TIMESTAMP + make_interval(secs => p_quote_ttl_seconds))
    RETURNING id INTO v_id; RETURN v_id; END; $$ LANGUAGE plpgsql;

COMMIT;