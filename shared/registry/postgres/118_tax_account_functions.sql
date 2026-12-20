-- ============================================================================
-- 118_tax_account_functions.sql
-- Vergi hesabı açma, otomatik vergi tahakkuku, tahakkuk bakiye senkronu,
-- tahakkuk değişmezlik koruması.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- KURUMUN BİR VERGİ DAİRESİ İÇİN HESAP AÇMASI
CREATE OR REPLACE FUNCTION fn_provision_tax_account( p_institution_id   INTEGER, p_authority_id INTEGER, p_currency SMALLINT,
    p_chart_account_id INTEGER ) RETURNS UUID AS $$ DECLARE v_inst_country SMALLINT; v_inst_active  BOOLEAN;
    v_auth government_tax_authorities%ROWTYPE; v_id UUID; BEGIN SELECT country_code, is_active
    INTO v_inst_country, v_inst_active FROM institutions WHERE id = p_institution_id; IF NOT FOUND OR NOT v_inst_active THEN
        RAISE EXCEPTION 'Kurum bulunamadı veya aktif değil: %', p_institution_id; END IF;
    SELECT * INTO v_auth FROM government_tax_authorities WHERE id = p_authority_id;
    IF NOT FOUND OR NOT v_auth.is_active THEN RAISE EXCEPTION 'Vergi dairesi bulunamadı veya aktif değil: %', p_authority_id;
    END IF; IF v_auth.accepted_currency <> p_currency THEN RAISE EXCEPTION 'Vergi dairesi yalnızca % para birimini kabul ediyor (istenen: %)',
        v_auth.accepted_currency, p_currency; END IF;
    IF v_auth.country_code <> v_inst_country AND NOT EXISTS ( SELECT 1 FROM institution_branches
        WHERE institution_id = p_institution_id AND country_code = v_auth.country_code AND is_active ) THEN
        RAISE EXCEPTION 'Kurumun bu ülkede (%) merkezi veya aktif şubesi yok!', v_auth.country_code; END IF;
    IF NOT EXISTS (SELECT 1 FROM chart_of_accounts WHERE id = p_chart_account_id AND institution_id = p_institution_id
        AND currency = p_currency AND is_active) THEN RAISE EXCEPTION 'GL hesabı bu kuruma ait aktif ve % para biriminde olmalı: %',
        p_currency, p_chart_account_id; END IF;
    INSERT INTO institution_government_tax_accounts (institution_id, government_tax_authority_id, chart_account_id, currency)
    VALUES (p_institution_id, p_authority_id, p_chart_account_id, p_currency)
    ON CONFLICT (institution_id, government_tax_authority_id, currency) DO NOTHING RETURNING id INTO v_id;
    IF v_id IS NULL THEN  SELECT id INTO v_id FROM institution_government_tax_accounts
        WHERE institution_id = p_institution_id AND government_tax_authority_id = p_authority_id AND currency = p_currency;
    END IF; RETURN v_id; END; $$ LANGUAGE plpgsql;

-- A) OTOMATİK VERGİ TAHAKKUKU
CREATE OR REPLACE FUNCTION fn_accrue_government_tax( p_institution_id INTEGER, p_tax_rate_rule_id INTEGER,
    p_transaction_id UUID, p_transaction_created_at TIMESTAMP WITH TIME ZONE,
    p_base_amount NUMERIC(18, 8),
    p_currency SMALLINT, p_debit_chart_account_id  INTEGER,
    p_branch_id  UUID DEFAULT NULL ) RETURNS UUID AS $$ DECLARE
    c_kind_accrual       CONSTANT SMALLINT := 0;
    c_period_open        CONSTANT SMALLINT := 0;
    c_ref_tax_accrual    CONSTANT SMALLINT := 13;
    v_inst_country SMALLINT; v_inst_active BOOLEAN; v_op_country SMALLINT; v_rule tax_rates_and_rules%ROWTYPE;
    v_auth_id  INTEGER; v_auth government_tax_authorities%ROWTYPE;
    v_acct institution_government_tax_accounts%ROWTYPE; v_decimals SMALLINT; v_cur_ok BOOLEAN;
    v_tax NUMERIC(18, 8); v_tx_date  DATE; v_period_id UUID; v_period_status SMALLINT;
    v_je UUID; v_accrual UUID; v_n INTEGER; BEGIN IF p_base_amount IS NULL OR p_base_amount < 0 THEN
        RAISE EXCEPTION 'Vergi matrahı negatif olamaz!'; END IF; IF p_base_amount = 0 THEN
        RETURN NULL; END IF;
    SELECT country_code, is_active INTO v_inst_country, v_inst_active FROM institutions WHERE id = p_institution_id;
    IF NOT FOUND OR NOT v_inst_active THEN
        RAISE EXCEPTION 'Kurum bulunamadı veya aktif değil: %', p_institution_id; END IF;
    IF p_branch_id IS NULL THEN v_op_country := v_inst_country; ELSE
        SELECT country_code INTO v_op_country FROM institution_branches
        WHERE id = p_branch_id AND institution_id = p_institution_id AND is_active;
        IF NOT FOUND THEN RAISE EXCEPTION 'Şube bu kuruma ait aktif bir şube değil: %', p_branch_id; END IF; END IF;
    IF NOT EXISTS (SELECT 1 FROM transactions WHERE id = p_transaction_id AND created_at = p_transaction_created_at) THEN
        RAISE EXCEPTION 'Üst işlem bulunamadı: %', p_transaction_id; END IF;
    v_tx_date := (p_transaction_created_at AT TIME ZONE 'UTC')::date;
    SELECT * INTO v_rule FROM tax_rates_and_rules WHERE id = p_tax_rate_rule_id;
    IF NOT FOUND OR NOT v_rule.is_active OR v_rule.effective_from > v_tx_date
       OR (v_rule.effective_until IS NOT NULL AND v_rule.effective_until < v_tx_date) THEN
        RAISE EXCEPTION 'Vergi kuralı geçersiz, pasif veya işlem tarihinde (%) geçerli değil! tax_rate_rule_id: %', v_tx_date, p_tax_rate_rule_id;
    END IF; IF v_rule.country_code <> v_op_country THEN
        RAISE EXCEPTION 'Vergi kuralının ülkesi (%) işlemin ülkesiyle (%) uyuşmuyor!', v_rule.country_code, v_op_country; END IF;
    IF v_rule.tax_authority_id IS NOT NULL THEN v_auth_id := v_rule.tax_authority_id; ELSE
        SELECT count(*), min(id) INTO v_n, v_auth_id FROM government_tax_authorities
        WHERE country_code = v_rule.country_code AND is_active AND accepted_currency = p_currency; IF v_n <> 1 THEN
            RAISE EXCEPTION 'Kuralda vergi dairesi yok ve ülkede (%) % para biriminde tek bir aktif daire bulunamadı (bulunan: %)!',
                v_rule.country_code, p_currency, v_n; END IF; END IF;
    SELECT * INTO v_auth FROM government_tax_authorities WHERE id = v_auth_id;
    IF NOT FOUND OR NOT v_auth.is_active THEN RAISE EXCEPTION 'Vergi dairesi bulunamadı veya aktif değil: %', v_auth_id;
    END IF; IF v_auth.accepted_currency <> p_currency THEN
        RAISE EXCEPTION 'Vergi dairesi % para birimini kabul ediyor, işlem % (çevrim kuralı tanımlı değil)!',
        v_auth.accepted_currency, p_currency; END IF; SELECT decimal_places, (is_active AND wallet_columns_provisioned)
    INTO v_decimals, v_cur_ok FROM supported_currencies WHERE currency_code = p_currency;
    IF NOT FOUND OR NOT v_cur_ok THEN RAISE EXCEPTION 'Para birimi desteklenmiyor: %', p_currency; END IF;
    v_tax := ROUND(p_base_amount * v_rule.tax_rate, v_decimals); IF v_tax <= 0 THEN RETURN NULL; END IF;
    SELECT * INTO v_acct FROM institution_government_tax_accounts WHERE institution_id = p_institution_id
    AND government_tax_authority_id = v_auth_id  AND currency = p_currency FOR UPDATE; IF NOT FOUND OR NOT v_acct.is_active THEN
        RAISE EXCEPTION 'Kurumun bu vergi dairesinde (%) % para biriminde aktif vergi hesabı yok! Önce fn_provision_tax_account çalıştırın.',
            v_auth_id, p_currency; END IF;
    IF EXISTS ( SELECT 1 FROM tax_accruals a WHERE a.transaction_id = p_transaction_id AND a.transaction_created_at = p_transaction_created_at
          AND a.tax_rate_rule_id = p_tax_rate_rule_id AND a.institution_government_tax_account_id = v_acct.id
          AND a.branch_id IS NOT DISTINCT FROM p_branch_id AND a.accrual_kind = c_kind_accrual
          AND NOT EXISTS (SELECT 1 FROM tax_accruals r WHERE r.reversal_of_accrual_id = a.id) ) THEN
        RAISE EXCEPTION 'Bu işlem için aynı kuralla tahakkuk zaten yapılmış! transaction_id: %, kural: %', p_transaction_id, p_tax_rate_rule_id; END IF;
    SELECT id, filing_status INTO v_period_id, v_period_status FROM tax_filing_periods
    WHERE institution_government_tax_account_id = v_acct.id AND period_start <= v_tx_date AND period_end >= v_tx_date
    ORDER BY period_start DESC LIMIT 1; IF FOUND AND v_period_status <> c_period_open THEN
        RAISE EXCEPTION 'İşlemin ait olduğu beyan dönemi kapanmış (durum: %), tahakkuk açık döneme düzeltme olarak yapılmalı!', v_period_status; END IF;
    IF NOT EXISTS (SELECT 1 FROM chart_of_accounts WHERE id = p_debit_chart_account_id AND institution_id = p_institution_id
        AND currency = p_currency AND is_active AND id <> v_acct.chart_account_id) THEN RAISE EXCEPTION
        'Borç hesabı bu kuruma ait aktif, % para biriminde ve ödenecek vergi hesabından farklı olmalı!', p_currency; END IF;
    INSERT INTO journal_entries (institution_id, entry_number, journal_entry_description, reference_type, reference_id)
    VALUES (p_institution_id, 'JE-TAX-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 16)),
            'Otomatik vergi tahakkuku (' || v_auth.authority_name || ')', c_ref_tax_accrual, p_transaction_id) RETURNING id INTO v_je;
    INSERT INTO journal_entry_lines (institution_id, journal_entry_id, account_id, debit_amount, credit_amount, currency, line_description)
    VALUES (p_institution_id, v_je, p_debit_chart_account_id, v_tax, 0, p_currency, 'Vergi tahakkuku - borç');
    INSERT INTO journal_entry_lines (institution_id, journal_entry_id, account_id, debit_amount, credit_amount, currency, line_description)
    VALUES (p_institution_id, v_je, v_acct.chart_account_id, 0, v_tax, p_currency,
            'Ödenecek vergi - ' || v_auth.authority_name);
    INSERT INTO tax_accruals ( institution_government_tax_account_id, tax_rate_rule_id, tax_filing_period_id, branch_id,
    accrual_kind, transaction_id, transaction_created_at, base_amount, tax_amount, currency, journal_entry_id)
    VALUES (v_acct.id, p_tax_rate_rule_id, v_period_id, p_branch_id, c_kind_accrual, p_transaction_id, p_transaction_created_at,
            p_base_amount, v_tax, p_currency, v_je) RETURNING id INTO v_accrual; RETURN v_accrual; END; $$ LANGUAGE plpgsql;

-- B) TAHAKKUK BAKİYESİ + DÖNEM TOPLAMI (INSERT) ve DEĞİŞMEZLİK KORUMASI (UPDATE/DELETE)
CREATE OR REPLACE FUNCTION fn_sync_tax_accrual_balance() RETURNS TRIGGER AS $$ DECLARE
    c_kind_reversal CONSTANT SMALLINT := 1;
    v_sign INTEGER := CASE WHEN NEW.accrual_kind = c_kind_reversal THEN -1 ELSE 1 END; v_rows INTEGER; BEGIN
    UPDATE institution_government_tax_accounts SET accrued_balance = accrued_balance + v_sign * NEW.tax_amount,
        total_accrued_lifetime = total_accrued_lifetime + v_sign * NEW.tax_amount,
        updated_at = CURRENT_TIMESTAMP WHERE id = NEW.institution_government_tax_account_id
      AND (v_sign > 0 OR accrued_balance >= NEW.tax_amount); GET DIAGNOSTICS v_rows = ROW_COUNT; IF v_rows = 0 THEN
        RAISE EXCEPTION 'Ters kayıt, tahakkuk bakiyesini negatife düşürür (bakiye yetersiz; önce ödeme iadesi gerekir)! account: %',
            NEW.institution_government_tax_account_id; END IF; IF NEW.tax_filing_period_id IS NOT NULL THEN
        UPDATE tax_filing_periods SET total_tax_amount = total_tax_amount + v_sign * NEW.tax_amount, updated_at = CURRENT_TIMESTAMP
        WHERE id = NEW.tax_filing_period_id; END IF; RETURN NULL; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_guard_tax_accrual_change() RETURNS TRIGGER AS $$ DECLARE
    c_period_open CONSTANT SMALLINT := 0; c_kind_reversal CONSTANT SMALLINT := 1; v_acct UUID; v_status SMALLINT; BEGIN
    IF TG_OP = 'DELETE' THEN RAISE EXCEPTION 'Vergi tahakkuk kayıtları silinemez, ters kayıt kullanın! id: %', OLD.id; END IF;
    IF OLD.tax_filing_period_id IS NOT NULL OR (to_jsonb(NEW) - 'tax_filing_period_id') IS DISTINCT
       FROM (to_jsonb(OLD) - 'tax_filing_period_id') THEN RAISE EXCEPTION
       'Vergi tahakkuk kayıtları değiştirilemez, ters kayıt kullanın! id: %', OLD.id; END IF;
    IF NEW.tax_filing_period_id IS NULL THEN RETURN NEW; END IF;
    SELECT institution_government_tax_account_id, filing_status INTO v_acct, v_status
    FROM tax_filing_periods WHERE id = NEW.tax_filing_period_id FOR UPDATE;
    IF NOT FOUND OR v_acct <> NEW.institution_government_tax_account_id THEN
        RAISE EXCEPTION 'Beyan dönemi bulunamadı veya bu vergi hesabına ait değil!'; END IF;
    IF v_status <> c_period_open THEN RAISE EXCEPTION 'Beyan dönemi açık değil (durum: %)!', v_status; END IF;
    UPDATE tax_filing_periods
    SET total_tax_amount = total_tax_amount + CASE WHEN NEW.accrual_kind = c_kind_reversal
    THEN -NEW.tax_amount ELSE NEW.tax_amount END, updated_at = CURRENT_TIMESTAMP WHERE id = NEW.tax_filing_period_id;
    RETURN NEW; END; $$ LANGUAGE plpgsql;

COMMIT;