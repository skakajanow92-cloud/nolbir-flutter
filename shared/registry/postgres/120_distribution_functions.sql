-- ============================================================================
-- 120_distribution_functions.sql
-- Kurum kâr payı / temettü dağıtım fonksiyonu.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- KURUM BAZLI KÂR PAYI / TEMETTÜ DAĞITIM FONKSİYONU
CREATE OR REPLACE FUNCTION fn_distribute_institution_profit(p_distribution_id     UUID, p_executed_by_user_id INTEGER,
    p_equity_account_id   INTEGER,
    p_wallet_account_id   INTEGER,
    p_dividend_tax_type   SMALLINT DEFAULT NULL )
RETURNS BOOLEAN AS $$ DECLARE
    c_tx_type_dividend CONSTANT SMALLINT := 8; c_tx_status_completed CONSTANT SMALLINT := 1; c_ref_type_dividend CONSTANT SMALLINT := 12;
    c_wallet_user CONSTANT SMALLINT := 0; c_wallet_institution  CONSTANT SMALLINT := 1;
    v_pd profit_distributions%ROWTYPE; v_country SMALLINT; v_decimals SMALLINT; v_cur_active BOOLEAN;
    v_cur_prov BOOLEAN; v_approval_st SMALLINT; v_total_share NUMERIC(9,8); v_count INTEGER; v_i INTEGER := 0;
    v_inst_wallet_id UUID; v_je_id UUID; v_tax_rule_id   INTEGER; v_tax_authority INTEGER; v_tax_rate NUMERIC(5,4);
    v_tax_acct_id UUID; v_tax_chart_id  INTEGER; r_sh RECORD; v_user_wallet_id UUID; v_user_wallet_st SMALLINT;
    v_gross DECIMAL(18,8); v_withheld DECIMAL(18,8); v_net DECIMAL(18,8); v_allocated DECIMAL(18,8) := 0;
    v_total_net DECIMAL(18,8) := 0; v_total_tax DECIMAL(18,8) := 0; v_tx_id UUID; v_tx_created TIMESTAMP WITH TIME ZONE;
    v_accrual_id    UUID; BEGIN
    SELECT * INTO v_pd FROM profit_distributions WHERE id = p_distribution_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Dağıtım kaydı bulunamadı: %', p_distribution_id;
    END IF; IF v_pd.distribution_status <> 1 THEN
        RAISE EXCEPTION 'Dağıtım ONAYLANDI durumunda değil (durum: %)', v_pd.distribution_status; END IF;
    SELECT approval_status INTO v_approval_st FROM approvals WHERE id = v_pd.approval_id;
    IF v_approval_st IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'Bağlı onay APPROVED değil (approval_id: %)', v_pd.approval_id;  END IF;
    SELECT country_code INTO v_country FROM institutions WHERE id = v_pd.institution_id FOR UPDATE;
    SELECT decimal_places, is_active, wallet_columns_provisioned
      INTO v_decimals, v_cur_active, v_cur_prov FROM supported_currencies WHERE currency_code = v_pd.currency;
    IF NOT FOUND OR NOT v_cur_active OR NOT v_cur_prov THEN
        RAISE EXCEPTION 'Para birimi desteklenmiyor veya cüzdan hazır değil: %', v_pd.currency; END IF;
    IF (SELECT count(*) FROM chart_of_accounts WHERE id IN (p_equity_account_id, p_wallet_account_id)
        AND institution_id = v_pd.institution_id AND currency = v_pd.currency AND is_active) <> 2 THEN
        RAISE EXCEPTION 'Özkaynak/cüzdan hesabı bu kuruma ait aktif ve % para biriminde olmalı', v_pd.currency; END IF;
    SELECT COALESCE(SUM(share_percentage), 0), count(*) INTO v_total_share, v_count FROM institution_shareholders
    WHERE institution_id = v_pd.institution_id AND is_active; IF v_count = 0 OR v_total_share <> 1.00000000 THEN
        RAISE EXCEPTION 'Aktif ortak hisseleri toplamı %%100 değil (toplam: %%%)', ROUND(v_total_share * 100, 4); END IF;
    SELECT id INTO v_inst_wallet_id FROM wallets
    WHERE institution_id = v_pd.institution_id AND currency = v_pd.currency AND wallet_status <> 2
    FOR UPDATE; IF NOT FOUND THEN RAISE EXCEPTION 'Kurumun % para biriminde cüzdanı yok', v_pd.currency; END IF;
    IF p_dividend_tax_type IS NOT NULL THEN SELECT id, tax_authority_id, tax_rate INTO v_tax_rule_id, v_tax_authority, v_tax_rate
        FROM tax_rates_and_rules WHERE country_code = v_country AND tax_type = p_dividend_tax_type
          AND is_withholding AND is_active AND effective_from <= CURRENT_DATE
          AND (effective_until IS NULL OR effective_until >= CURRENT_DATE) ORDER BY effective_from DESC LIMIT 1;
        IF NOT FOUND OR v_tax_authority IS NULL THEN
            RAISE EXCEPTION 'Geçerli stopaj kuralı bulunamadı (ülke: %, tür: %)', v_country, p_dividend_tax_type; END IF;
        SELECT id, chart_account_id INTO v_tax_acct_id, v_tax_chart_id FROM institution_government_tax_accounts
        WHERE institution_id = v_pd.institution_id AND government_tax_authority_id = v_tax_authority
          AND currency = v_pd.currency AND is_active FOR UPDATE; IF NOT FOUND THEN
            RAISE EXCEPTION 'Kurumun bu vergi dairesinde % para biriminde vergi hesabı yok', v_pd.currency; END IF; END IF;
    INSERT INTO journal_entries (institution_id, entry_number, journal_entry_description, reference_type, reference_id)
    VALUES (v_pd.institution_id, 'JE-DIV-' || upper(substr(replace(p_distribution_id::text, '-', ''), 1, 16)),
            'Dönemsel kâr payı dağıtımı (' || v_pd.period_start || ' - ' || v_pd.period_end || ')',
            c_ref_type_dividend, p_distribution_id) RETURNING id INTO v_je_id;
    FOR r_sh IN SELECT id, user_id, share_percentage FROM institution_shareholders
        WHERE institution_id = v_pd.institution_id AND is_active ORDER BY share_percentage, id LOOP v_i := v_i + 1;
        IF v_i = v_count THEN v_gross := v_pd.distributable_amount - v_allocated; ELSE
            v_gross := ROUND(v_pd.distributable_amount * r_sh.share_percentage, v_decimals); END IF;
        v_allocated := v_allocated + v_gross; v_withheld := CASE WHEN v_tax_rule_id IS NULL THEN 0
                           ELSE ROUND(v_gross * v_tax_rate, v_decimals) END; v_net := v_gross - v_withheld;
        IF v_gross <= 0 OR v_net <= 0 THEN
            RAISE EXCEPTION 'Ortak % için hesaplanan tutar geçersiz (brüt: %, net: %)', r_sh.id, v_gross, v_net; END IF;
        SELECT id, wallet_status INTO v_user_wallet_id, v_user_wallet_st FROM wallets
        WHERE user_id = r_sh.user_id AND wallet_type = c_wallet_user AND currency = v_pd.currency AND wallet_status <> 2
        FOR UPDATE; IF NOT FOUND THEN INSERT INTO wallets (wallet_type, user_id, wallet_number, currency)
            VALUES (c_wallet_user, r_sh.user_id, 'W-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 18)),
             v_pd.currency) RETURNING id INTO v_user_wallet_id; ELSIF v_user_wallet_st <> 0 THEN
            RAISE EXCEPTION 'Ortak % cüzdanı aktif değil (durum: %)', r_sh.id, v_user_wallet_st; END IF;
        INSERT INTO transactions ( sender_wallet_id, sender_wallet_type, receiver_wallet_id, receiver_wallet_type,
            initiated_by_user_id, amount, currency, tx_type, transaction_status, transaction_metadata) VALUES (
            v_inst_wallet_id, c_wallet_institution, v_user_wallet_id, c_wallet_user,
            p_executed_by_user_id, v_net, v_pd.currency, c_tx_type_dividend, c_tx_status_completed,
            jsonb_build_object('profit_distribution_id', p_distribution_id, 'shareholder_id', r_sh.id))
        RETURNING id, created_at INTO v_tx_id, v_tx_created;
        UPDATE wallets SET balance = balance - v_net, updated_at = CURRENT_TIMESTAMP
        WHERE id = v_inst_wallet_id AND balance >= v_net; IF NOT FOUND THEN
            RAISE EXCEPTION 'Kurum cüzdanında yetersiz bakiye (gereken: %)', v_net; END IF;
        UPDATE wallets SET balance = balance + v_net, updated_at = CURRENT_TIMESTAMP WHERE id = v_user_wallet_id;
        v_accrual_id := NULL; IF v_withheld > 0 THEN INSERT INTO tax_accruals (
                institution_government_tax_account_id, tax_rate_rule_id, accrual_kind,
                transaction_id, transaction_created_at, base_amount, tax_amount, currency, journal_entry_id)
            VALUES (v_tax_acct_id, v_tax_rule_id, 0, v_tx_id, v_tx_created, v_gross, v_withheld, v_pd.currency, v_je_id)
            RETURNING id INTO v_accrual_id; END IF;
        INSERT INTO profit_distribution_lines ( institution_id, distribution_id, shareholder_id, user_id, share_percentage_snapshot,
            gross_amount, withheld_tax_amount, net_amount, tax_rate_rule_id, tax_accrual_id, transaction_id, transaction_created_at)
        VALUES ( v_pd.institution_id, p_distribution_id, r_sh.id, r_sh.user_id, r_sh.share_percentage,
            v_gross, v_withheld, v_net, CASE WHEN v_withheld > 0 THEN v_tax_rule_id END, v_accrual_id, v_tx_id, v_tx_created);
        v_total_net := v_total_net + v_net; v_total_tax := v_total_tax + v_withheld; END LOOP;
    INSERT INTO journal_entry_lines (institution_id, journal_entry_id, account_id, debit_amount, credit_amount, currency, line_description)
    VALUES (v_pd.institution_id, v_je_id, p_equity_account_id, v_pd.distributable_amount, 0, v_pd.currency, 'Dönem kârı temettü dağıtımı');
    INSERT INTO journal_entry_lines (institution_id, journal_entry_id, account_id, debit_amount, credit_amount, currency, line_description)
    VALUES (v_pd.institution_id, v_je_id, p_wallet_account_id, 0, v_total_net, v_pd.currency,
            'Ortaklara net temettü ödemesi (kurum cüzdanı)'); IF v_total_tax > 0 THEN
        INSERT INTO journal_entry_lines (institution_id, journal_entry_id, account_id, debit_amount, credit_amount, currency, line_description)
        VALUES (v_pd.institution_id, v_je_id, v_tax_chart_id, 0, v_total_tax, v_pd.currency, 'Temettü stopajı - ödenecek vergi'); END IF;
    UPDATE profit_distributions SET distribution_status = 2, journal_entry_id = v_je_id, completed_at = CURRENT_TIMESTAMP
    WHERE id = p_distribution_id; RETURN TRUE; END; $$ LANGUAGE plpgsql;

COMMIT;