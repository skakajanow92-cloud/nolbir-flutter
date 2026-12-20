-- ============================================================================
-- 205_tax_procedures.sql
-- Devlete vergi ödemesi (yevmiye + banka hareketi eşleştirmesi + dönem kapanışı).
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

CREATE OR REPLACE PROCEDURE sp_remit_government_tax( p_institution_government_tax_account_id UUID,
    p_real_world_account_id INTEGER, p_amount NUMERIC(18, 8), p_source_chart_account_id  INTEGER,
    p_issued_by_user_id INTEGER, p_tax_filing_period_id UUID DEFAULT NULL,
    p_remittance_reference VARCHAR(100) DEFAULT NULL, p_remittance_media_id UUID DEFAULT NULL,
    p_movement_id UUID DEFAULT NULL ) LANGUAGE plpgsql AS $$ DECLARE
    c_rwa_verified       CONSTANT SMALLINT := 1;
    c_rwa_role_reserve   CONSTANT SMALLINT := 1;
    c_rem_completed      CONSTANT SMALLINT := 1;
    c_period_paid        CONSTANT SMALLINT := 2;
    c_mov_unmatched CONSTANT SMALLINT := 0; c_mov_matched CONSTANT SMALLINT := 1;
    c_dir_outflow CONSTANT SMALLINT := 1; c_ref_tax_remittance CONSTANT SMALLINT := 14;
    v_acct institution_government_tax_accounts%ROWTYPE; v_rwa real_world_accounts%ROWTYPE; v_period tax_filing_periods%ROWTYPE;
    v_mov real_world_account_movements%ROWTYPE; v_rem_id UUID := gen_random_uuid(); v_je UUID; v_auth_name TEXT;
    v_paid_before NUMERIC(18, 8); BEGIN IF p_amount IS NULL OR p_amount <= 0 THEN
        RAISE EXCEPTION 'Ödeme tutarı sıfırdan büyük olmalıdır!'; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_issued_by_user_id AND is_active) THEN
        RAISE EXCEPTION 'Ödemeyi yapan kullanıcı bulunamadı veya aktif değil: %', p_issued_by_user_id; END IF;
    SELECT * INTO v_acct FROM institution_government_tax_accounts WHERE id = p_institution_government_tax_account_id
    FOR UPDATE; IF NOT FOUND THEN RAISE EXCEPTION 'Devlet vergi hesabı bulunamadı! id: %',
        p_institution_government_tax_account_id; END IF; IF p_amount > v_acct.accrued_balance THEN
        RAISE EXCEPTION 'Ödeme tutarı tahakkuk eden bakiyeyi aşamaz! Tahakkuk: %, Talep edilen: %',
        v_acct.accrued_balance, p_amount; END IF;
    SELECT a.authority_name INTO v_auth_name FROM government_tax_authorities a WHERE a.id = v_acct.government_tax_authority_id;
    SELECT * INTO v_rwa FROM real_world_accounts WHERE id = p_real_world_account_id;
    IF NOT FOUND OR v_rwa.owner_institution_id IS DISTINCT FROM v_acct.institution_id
       OR v_rwa.currency <> v_acct.currency OR NOT v_rwa.is_active OR v_rwa.verification_status <> c_rwa_verified THEN
        RAISE EXCEPTION 'Banka hesabı kuruma ait, aktif, doğrulanmış ve % para biriminde olmalı: %', v_acct.currency,
        p_real_world_account_id; END IF; IF v_rwa.account_role = c_rwa_role_reserve THEN
        RAISE EXCEPTION 'Müşteri fonu rezerv hesabından vergi ödemesi yapılamaz! account: %', p_real_world_account_id; END IF;
    IF NOT EXISTS (SELECT 1 FROM chart_of_accounts WHERE id = p_source_chart_account_id AND institution_id = v_acct.institution_id
        AND currency = v_acct.currency AND is_active AND real_world_account_id = p_real_world_account_id) THEN
        RAISE EXCEPTION 'GL hesabı bu kuruma ait, aktif, aynı para biriminde ve seçilen banka hesabına bağlı olmalı: %',
        p_source_chart_account_id; END IF;
    IF p_tax_filing_period_id IS NOT NULL THEN SELECT * INTO v_period FROM tax_filing_periods
        WHERE id = p_tax_filing_period_id AND institution_government_tax_account_id = v_acct.id FOR UPDATE;
        IF NOT FOUND THEN RAISE EXCEPTION 'Beyan dönemi bulunamadı veya bu vergi hesabına ait değil!'; END IF;
        IF v_period.filing_status = c_period_paid THEN RAISE EXCEPTION 'Bu beyan dönemi zaten ödenmiş!'; END IF;
        SELECT COALESCE(SUM(amount), 0) INTO v_paid_before FROM government_tax_remittances
        WHERE tax_filing_period_id = p_tax_filing_period_id AND government_tax_remittance_status = c_rem_completed;
        IF v_paid_before + p_amount > v_period.total_tax_amount THEN
            RAISE EXCEPTION 'Ödeme dönem borcunu aşıyor! Dönem tutarı: %, önceki ödemeler: %, talep: %',
                v_period.total_tax_amount, v_paid_before, p_amount; END IF; END IF;
    IF p_movement_id IS NOT NULL THEN SELECT * INTO v_mov FROM real_world_account_movements
        WHERE id = p_movement_id FOR UPDATE; IF NOT FOUND OR v_mov.real_world_account_id <> p_real_world_account_id
           OR v_mov.direction <> c_dir_outflow OR v_mov.amount <> p_amount
           OR v_mov.currency <> v_acct.currency OR v_mov.movement_status <> c_mov_unmatched THEN
           RAISE EXCEPTION 'Banka hareketi bu ödemeyle eşleşmiyor (hesap/yön/tutar/para birimi/durum)! movement_id: %',
           p_movement_id; END IF; END IF;
    INSERT INTO journal_entries (institution_id, entry_number, journal_entry_description, reference_type, reference_id)
    VALUES (v_acct.institution_id, 'JE-TAXPAY-' || upper(substr(replace(v_rem_id::text, '-', ''), 1, 16)),
            'Devlete vergi ödemesi (' || COALESCE(v_auth_name, '-') || ')', c_ref_tax_remittance, v_rem_id)
    RETURNING id INTO v_je;
    INSERT INTO journal_entry_lines (institution_id, journal_entry_id, account_id, debit_amount, credit_amount, currency, line_description)
    VALUES (v_acct.institution_id, v_je, v_acct.chart_account_id, p_amount, 0, v_acct.currency, 'Vergi ödemesi - ödenecek vergi kapama');
    INSERT INTO journal_entry_lines (institution_id, journal_entry_id, account_id, debit_amount, credit_amount, currency, line_description)
    VALUES (v_acct.institution_id, v_je, p_source_chart_account_id, 0, p_amount, v_acct.currency, 'Vergi ödemesi - banka çıkışı');
    INSERT INTO government_tax_remittances ( id, institution_id, institution_government_tax_account_id, tax_filing_period_id,
    real_world_account_id, movement_id, amount, currency, remittance_reference, remittance_media_id, journal_entry_id, issued_by_user_id,
        government_tax_remittance_status) VALUES ( v_rem_id, v_acct.institution_id, v_acct.id, p_tax_filing_period_id,
        p_real_world_account_id, p_movement_id, p_amount, v_acct.currency, p_remittance_reference, p_remittance_media_id,
        v_je, p_issued_by_user_id, c_rem_completed); UPDATE institution_government_tax_accounts
    SET accrued_balance = accrued_balance - p_amount, total_remitted_lifetime = total_remitted_lifetime + p_amount,
        updated_at = CURRENT_TIMESTAMP WHERE id = v_acct.id; IF p_tax_filing_period_id IS NOT NULL
    AND v_paid_before + p_amount >= v_period.total_tax_amount THEN
        UPDATE tax_filing_periods SET filing_status = c_period_paid, updated_at = CURRENT_TIMESTAMP
        WHERE id = p_tax_filing_period_id; END IF; IF p_movement_id IS NOT NULL THEN
        UPDATE real_world_account_movements SET movement_status = c_mov_matched, journal_entry_id = v_je,
            updated_at = CURRENT_TIMESTAMP WHERE id = p_movement_id; END IF; END; $$;

COMMIT;