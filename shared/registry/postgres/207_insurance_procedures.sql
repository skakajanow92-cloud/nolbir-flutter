-- ============================================================================
-- 207_insurance_procedures.sql
-- Sigorta: prim tahsilatı, hasar sonuçlandırma, tazminat ödemesi.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- PRİM TAHSİLATI
CREATE OR REPLACE PROCEDURE sp_pay_insurance_premium( p_premium_payment_id UUID,
    p_wallet_chart_account_id          INTEGER,
    p_premium_revenue_chart_account_id INTEGER,
    p_initiated_by_user_id             INTEGER DEFAULT NULL,
    p_tax_rate_rule_id                 INTEGER DEFAULT NULL ) LANGUAGE plpgsql AS $$ DECLARE
    c_pay_paid       CONSTANT SMALLINT := 1;
    c_pay_overdue    CONSTANT SMALLINT := 2;c_pay_cancelled  CONSTANT SMALLINT := 3;
    c_pol_first_premium_pending CONSTANT SMALLINT := 0;
    c_pol_active CONSTANT SMALLINT := 1; c_pol_overdue CONSTANT SMALLINT := 2; c_pol_cancelled  CONSTANT SMALLINT := 3;
    c_pol_expired CONSTANT SMALLINT := 4; c_wallet_user CONSTANT SMALLINT := 0; c_tx_premium CONSTANT SMALLINT := 15;
    c_ref_premium CONSTANT SMALLINT := 23; v_pay insurance_premium_payments%ROWTYPE; v_pol insurance_policies%ROWTYPE;
    v_inst_active BOOLEAN; v_initiator INTEGER; v_wallet_owner INTEGER; v_payer_wallet UUID; v_insurer_wallet UUID;
    v_total NUMERIC(18, 8); v_tx_id UUID; v_tx_at TIMESTAMP WITH TIME ZONE; v_je UUID; v_accrual UUID; v_computed_tax NUMERIC(18, 8); BEGIN
    SELECT * INTO v_pay FROM insurance_premium_payments WHERE id = p_premium_payment_id FOR UPDATE; IF NOT FOUND THEN
        RAISE EXCEPTION 'Prim ödemesi kaydı bulunamadı! id: %', p_premium_payment_id; END IF;
    IF v_pay.insurance_premium_payment_status = c_pay_paid THEN RAISE EXCEPTION 'Bu prim zaten ödenmiş!'; END IF;
    IF v_pay.insurance_premium_payment_status = c_pay_cancelled THEN RAISE EXCEPTION 'Bu prim ödemesi iptal edilmiş!'; END IF;
    SELECT * INTO v_pol FROM insurance_policies
    WHERE id = v_pay.policy_id AND issuing_institution_id = v_pay.institution_id FOR UPDATE; IF NOT FOUND THEN
        RAISE EXCEPTION 'Poliçe bulunamadı! policy_id: %', v_pay.policy_id; END IF;
    IF v_pol.insurance_policy_status IN (c_pol_cancelled, c_pol_expired) THEN
        RAISE EXCEPTION 'İptal edilmiş veya süresi dolmuş poliçeye prim tahsil edilemez! (durum: %)', v_pol.insurance_policy_status;
    END IF; IF v_pay.currency <> v_pol.premium_currency THEN
        RAISE EXCEPTION 'Prim para birimi poliçeyle uyuşmuyor (prim: %, poliçe: %)', v_pay.currency, v_pol.premium_currency; END IF;
    SELECT is_active INTO v_inst_active FROM institutions WHERE id = v_pay.institution_id;
    IF NOT COALESCE(v_inst_active, false) THEN RAISE EXCEPTION 'Sigortacı kurum aktif değil: %', v_pay.institution_id; END IF;
    IF p_initiated_by_user_id IS NULL THEN IF NOT v_pol.auto_pay THEN
            RAISE EXCEPTION 'Otomatik tahsilat için poliçede auto_pay açık olmalıdır! policy_id: %', v_pol.id; END IF;
        v_initiator := v_pol.policyholder_user_id; ELSIF p_initiated_by_user_id <> v_pol.policyholder_user_id THEN
        RAISE EXCEPTION 'Primi yalnızca poliçe sahibi ödeyebilir! user_id: %', p_initiated_by_user_id; ELSE
        v_initiator := p_initiated_by_user_id; END IF;
    IF v_pol.payment_wallet_id IS NOT NULL THEN
        SELECT user_id INTO v_wallet_owner FROM wallets WHERE id = v_pol.payment_wallet_id;
        IF v_wallet_owner IS DISTINCT FROM v_pol.policyholder_user_id THEN
            RAISE EXCEPTION 'Poliçedeki ödeme cüzdanı poliçe sahibine ait değil! wallet_id: %', v_pol.payment_wallet_id; END IF;
        v_payer_wallet := v_pol.payment_wallet_id; ELSE SELECT id INTO v_payer_wallet FROM wallets
        WHERE user_id = v_pol.policyholder_user_id AND wallet_type = c_wallet_user
          AND currency = v_pay.currency AND wallet_status <> 2; IF NOT FOUND THEN
            RAISE EXCEPTION 'Poliçe sahibinin % para biriminde cüzdanı yok!', v_pay.currency; END IF; END IF;
    SELECT id INTO v_insurer_wallet FROM wallets
    WHERE institution_id = v_pay.institution_id AND currency = v_pay.currency AND wallet_status <> 2;
    IF NOT FOUND THEN RAISE EXCEPTION 'Sigortacının % para biriminde cüzdanı yok!', v_pay.currency; END IF;
    IF p_wallet_chart_account_id = p_premium_revenue_chart_account_id
       OR (SELECT count(*) FROM chart_of_accounts WHERE id IN (p_wallet_chart_account_id, p_premium_revenue_chart_account_id)
             AND institution_id = v_pay.institution_id AND currency = v_pay.currency AND is_active) <> 2 THEN
        RAISE EXCEPTION 'GL hesapları farklı olmalı ve sigortacı kuruma ait, aktif, % para biriminde olmalı', v_pay.currency; END IF;
    IF v_pay.tax_amount > 0 AND p_tax_rate_rule_id IS NULL THEN
        RAISE EXCEPTION 'Prim vergi içeriyor (%), vergi kuralı (p_tax_rate_rule_id) belirtilmelidir!', v_pay.tax_amount; END IF;
    v_total := v_pay.amount + v_pay.tax_amount;
    SELECT o_transaction_id, o_created_at INTO v_tx_id, v_tx_at
    FROM fn_wallet_post_transfer(v_payer_wallet, v_insurer_wallet, v_initiator, v_total, v_pay.currency, c_tx_premium,
                                 jsonb_build_object('premium_payment_id', p_premium_payment_id, 'policy_id', v_pol.id));
    INSERT INTO journal_entries (institution_id, entry_number, journal_entry_description, reference_type, reference_id)
    VALUES (v_pay.institution_id, 'JE-PREM-' || upper(substr(replace(p_premium_payment_id::text, '-', ''), 1, 16)),
            'Sigorta prim tahsilatı (poliçe ' || v_pol.policy_number || ')', c_ref_premium, p_premium_payment_id) RETURNING id INTO v_je;
    INSERT INTO journal_entry_lines (institution_id, journal_entry_id, account_id, debit_amount, credit_amount, currency, line_description)
    VALUES (v_pay.institution_id, v_je, p_wallet_chart_account_id, v_pay.amount, 0, v_pay.currency,
            'Prim tahsilatı - poliçe ' || v_pol.policy_number);
    INSERT INTO journal_entry_lines (institution_id, journal_entry_id, account_id, debit_amount, credit_amount, currency, line_description)
    VALUES (v_pay.institution_id, v_je, p_premium_revenue_chart_account_id, 0, v_pay.amount, v_pay.currency,
            'Prim geliri - poliçe ' || v_pol.policy_number);
    IF v_pay.tax_amount > 0 THEN v_accrual := fn_accrue_government_tax(v_pay.institution_id, p_tax_rate_rule_id, v_tx_id, v_tx_at,
        v_pay.amount, v_pay.currency, p_wallet_chart_account_id); SELECT tax_amount INTO v_computed_tax FROM tax_accruals WHERE id = v_accrual;
        IF v_computed_tax IS DISTINCT FROM v_pay.tax_amount THEN
            RAISE EXCEPTION 'Kuraldan hesaplanan vergi (%) prim kaydındaki vergiyle (%) uyuşmuyor!', v_computed_tax, v_pay.tax_amount;
        END IF; END IF; UPDATE insurance_premium_payments
    SET insurance_premium_payment_status = c_pay_paid, paid_at = CURRENT_TIMESTAMP,
        transaction_id = v_tx_id, transaction_created_at = v_tx_at, journal_entry_id = v_je WHERE id = p_premium_payment_id;
    IF v_pol.insurance_policy_status IN (c_pol_first_premium_pending, c_pol_overdue)
       AND NOT EXISTS (SELECT 1 FROM insurance_premium_payments WHERE policy_id = v_pol.id AND id <> p_premium_payment_id
         AND insurance_premium_payment_status = c_pay_overdue) THEN UPDATE insurance_policies SET insurance_policy_status = c_pol_active,
        updated_at = CURRENT_TIMESTAMP WHERE id = v_pol.id; END IF; END; $$;

-- HASAR SONUÇLANDIRMA
CREATE OR REPLACE PROCEDURE sp_adjudicate_insurance_claim( p_claim_id UUID, p_reviewed_by_user_id INTEGER,
    p_decision            SMALLINT, p_decided_amount NUMERIC(18, 8) DEFAULT NULL, p_notes  TEXT DEFAULT NULL,
    p_rejection_reason    TEXT DEFAULT NULL, p_payee_user_id       INTEGER DEFAULT NULL) LANGUAGE plpgsql AS $$ DECLARE
    c_dec_review    CONSTANT SMALLINT := 0;
    c_dec_approve CONSTANT SMALLINT := 1;c_dec_partial CONSTANT SMALLINT := 2;c_dec_reject CONSTANT SMALLINT := 3;c_dec_more_docs CONSTANT SMALLINT := 4;
    c_claim_reported CONSTANT SMALLINT := 0;  c_claim_under_review CONSTANT SMALLINT := 1; c_claim_approved CONSTANT SMALLINT := 2;
    c_claim_partial CONSTANT SMALLINT := 3; c_claim_rejected CONSTANT SMALLINT := 4; c_claim_paid CONSTANT SMALLINT := 5;
    c_claim_disputed     CONSTANT SMALLINT := 6; c_pol_first_premium_pending CONSTANT SMALLINT := 0;
    c_payout_pending   CONSTANT SMALLINT := 0;
    c_payout_paid      CONSTANT SMALLINT := 1; c_payout_cancelled CONSTANT SMALLINT := 2;
    v_claim insurance_claims%ROWTYPE; v_pol insurance_policies%ROWTYPE; v_prod insurance_product_details%ROWTYPE;
    v_inst_active BOOLEAN; v_payee INTEGER; v_cover_from DATE; v_cover_to DATE; v_limit NUMERIC(18, 8); v_used NUMERIC(18, 8); BEGIN
    SELECT * INTO v_claim FROM insurance_claims WHERE id = p_claim_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Hasar dosyası bulunamadı! id: %', p_claim_id; END IF;
    IF v_claim.insurance_claim_status NOT IN (c_claim_reported, c_claim_under_review, c_claim_disputed) THEN
        RAISE EXCEPTION 'Bu hasar dosyası sonuçlanmış, yeniden karar verilemez (insurance_claim_status: %)!', v_claim.insurance_claim_status; END IF;
    IF p_decision NOT IN (c_dec_review, c_dec_approve, c_dec_partial, c_dec_reject, c_dec_more_docs) THEN
        RAISE EXCEPTION 'Geçersiz karar: %', p_decision; END IF;
    SELECT * INTO v_pol FROM insurance_policies WHERE id = v_claim.policy_id
    AND issuing_institution_id = v_claim.institution_id FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Poliçe bulunamadı! policy_id: %', v_claim.policy_id; END IF;
    SELECT is_active INTO v_inst_active FROM institutions WHERE id = v_claim.institution_id;
    IF NOT COALESCE(v_inst_active, false) THEN
        RAISE EXCEPTION 'Sigortacı kurum aktif değil: %', v_claim.institution_id; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_reviewed_by_user_id AND is_active)
       OR NOT fn_is_user_affiliated_with_institution(p_reviewed_by_user_id, v_claim.institution_id) THEN
        RAISE EXCEPTION 'Karar veren kullanıcı sigortacı kurumun aktif çalışanı olmalıdır! user_id: %', p_reviewed_by_user_id; END IF;
    IF p_reviewed_by_user_id IN (v_claim.claimant_user_id, v_pol.policyholder_user_id)
       OR p_reviewed_by_user_id IS NOT DISTINCT FROM v_pol.insured_user_id THEN
        RAISE EXCEPTION 'Çıkar çatışması: Hasar eksperi talep sahibi, poliçe sahibi veya sigortalı olamaz! user_id: %', p_reviewed_by_user_id; END IF;
    IF EXISTS (SELECT 1 FROM insurance_claim_payouts
               WHERE claim_id = p_claim_id AND insurance_claim_payout_status = c_payout_paid) THEN
        RAISE EXCEPTION 'Ödemesi yapılmış hasar yeniden sonuçlandırılamaz! claim_id: %', p_claim_id; END IF;
    IF p_decision IN (c_dec_approve, c_dec_partial) THEN IF p_decided_amount IS NULL OR p_decided_amount <= 0 THEN
        RAISE EXCEPTION 'Onay için geçerli bir tutar belirtilmelidir!'; END IF;
        IF p_decision = c_dec_approve AND p_decided_amount <> v_claim.claimed_amount THEN
            RAISE EXCEPTION 'Tam onayda tutar talep edilene eşit olmalı (%); aksi halde kısmi onay kullanın!',
            v_claim.claimed_amount; END IF; IF p_decision = c_dec_partial AND p_decided_amount >= v_claim.claimed_amount THEN
            RAISE EXCEPTION 'Kısmi onay tutarı talep edilen tutardan küçük olmalı (%)!', v_claim.claimed_amount; END IF;
        IF v_pol.insurance_policy_status = c_pol_first_premium_pending THEN
            RAISE EXCEPTION 'İlk primi ödenmemiş poliçe için tazminat onaylanamaz!'; END IF;
        SELECT * INTO v_prod FROM insurance_product_details
        WHERE listing_id = v_pol.listing_id AND institution_id = v_pol.issuing_institution_id;
        IF NOT FOUND THEN RAISE EXCEPTION 'Poliçenin ürün detayı bulunamadı! listing_id: %', v_pol.listing_id; END IF;
        IF v_claim.currency <> v_prod.currency THEN RAISE EXCEPTION
            'Hasar para birimi (%) ürün para biriminden (%) farklı, çevrim kuralı tanımlı değil!', v_claim.currency, v_prod.currency; END IF;
        v_cover_from := ((v_pol.coverage_start_at AT TIME ZONE 'UTC') + make_interval(days => v_prod.waiting_period_days))::date;
        v_cover_to   := (v_pol.coverage_end_at AT TIME ZONE 'UTC')::date;
        IF v_claim.incident_date < v_cover_from OR v_claim.incident_date > v_cover_to THEN
            RAISE EXCEPTION 'Olay tarihi (%) teminat dönemi dışında (bekleme süresi dahil % - %); hasar reddedilmelidir!',
                v_claim.incident_date, v_cover_from, v_cover_to; END IF;
        IF v_pol.cancelled_at IS NOT NULL AND v_claim.incident_date >= (v_pol.cancelled_at AT TIME ZONE 'UTC')::date THEN
            RAISE EXCEPTION 'Olay, poliçenin iptalinden sonra gerçekleşmiş; hasar reddedilmelidir!'; END IF;
        v_limit := LEAST(v_pol.sum_insured_amount, v_prod.max_coverage_amount);
        SELECT COALESCE(SUM(approved_amount), 0) INTO v_used FROM insurance_claims
        WHERE policy_id = v_pol.id AND id <> p_claim_id AND insurance_claim_status
          IN (c_claim_approved, c_claim_partial, c_claim_paid); IF p_decided_amount > v_limit - v_used THEN RAISE EXCEPTION
            'Onaylanan tutar kalan teminatı aşıyor! Kalan: %, istenen: %', v_limit - v_used, p_decided_amount;END IF;
        v_payee := COALESCE(p_payee_user_id, v_claim.claimant_user_id);
        IF v_payee <> v_claim.claimant_user_id AND NOT EXISTS ( SELECT 1 FROM insurance_policy_beneficiaries
            WHERE policy_id = v_pol.id AND beneficiary_user_id = v_payee AND is_active ) THEN
            RAISE EXCEPTION 'Ödeme yapılacak kişi talep sahibi veya poliçenin aktif lehtarı olmalıdır! user_id: %', v_payee; END IF;
        IF NOT EXISTS (SELECT 1 FROM users WHERE id = v_payee AND is_active) THEN
            RAISE EXCEPTION 'Ödeme yapılacak kullanıcı aktif değil: %', v_payee; END IF;
    ELSIF p_decision = c_dec_reject THEN IF COALESCE(btrim(p_rejection_reason), '') = '' THEN
            RAISE EXCEPTION 'Red için gerekçe (p_rejection_reason) zorunludur!'; END IF;
    ELSIF p_decision = c_dec_more_docs THEN IF COALESCE(btrim(p_notes), '') = '' THEN
            RAISE EXCEPTION 'Ek belge istenirken nelerin istendiği (p_notes) yazılmalıdır!'; END IF; END IF;
    INSERT INTO insurance_claim_adjudications (
        institution_id, claim_id, reviewed_by_worker_id, decision, decided_amount, rejection_reason, notes)
    VALUES ( v_claim.institution_id, p_claim_id, p_reviewed_by_user_id, p_decision,
        CASE WHEN p_decision IN (c_dec_approve, c_dec_partial) THEN p_decided_amount END,
        CASE WHEN p_decision = c_dec_reject THEN p_rejection_reason END, p_notes);
    UPDATE insurance_claim_payouts SET insurance_claim_payout_status = c_payout_cancelled
    WHERE claim_id = p_claim_id AND insurance_claim_payout_status = c_payout_pending;
    IF p_decision IN (c_dec_approve, c_dec_partial) THEN UPDATE insurance_claims
        SET insurance_claim_status = CASE p_decision WHEN c_dec_approve THEN c_claim_approved ELSE c_claim_partial END,
            approved_amount = p_decided_amount, updated_at = CURRENT_TIMESTAMP WHERE id = p_claim_id;
        INSERT INTO insurance_claim_payouts (institution_id, claim_id, payee_user_id, payout_amount, currency, issued_by_user_id)
        VALUES (v_claim.institution_id, p_claim_id, v_payee, p_decided_amount, v_claim.currency, p_reviewed_by_user_id);
    ELSIF p_decision = c_dec_reject THEN UPDATE insurance_claims SET insurance_claim_status = c_claim_rejected,
        approved_amount = 0, updated_at = CURRENT_TIMESTAMP WHERE id = p_claim_id; ELSE
        UPDATE insurance_claims SET insurance_claim_status = c_claim_under_review, approved_amount = 0,
        updated_at = CURRENT_TIMESTAMP WHERE id = p_claim_id; END IF; END; $$;

-- TAZMİNAT ÖDEMESİ
CREATE OR REPLACE PROCEDURE sp_pay_insurance_claim_payout( p_payout_id UUID, p_approved_by_user_id INTEGER,
    p_claim_expense_chart_account_id INTEGER, p_wallet_chart_account_id INTEGER) LANGUAGE plpgsql AS $$ DECLARE
    c_payout_pending  CONSTANT SMALLINT := 0; c_payout_paid CONSTANT SMALLINT := 1; c_claim_approved  CONSTANT SMALLINT := 2;
    c_claim_partial CONSTANT SMALLINT := 3; c_claim_paid CONSTANT SMALLINT := 5; c_wallet_user CONSTANT SMALLINT := 0;
    c_tx_claim_payout CONSTANT SMALLINT := 16; c_ref_claim_payout CONSTANT SMALLINT := 24;
    v_pay insurance_claim_payouts%ROWTYPE; v_claim insurance_claims%ROWTYPE; v_insurer_wallet UUID; v_payee_wallet   UUID;
    v_tx_id UUID; v_tx_at TIMESTAMP WITH TIME ZONE; v_je UUID; v_paid_total NUMERIC(18, 8); BEGIN
    SELECT * INTO v_pay FROM insurance_claim_payouts WHERE id = p_payout_id FOR UPDATE; IF NOT FOUND THEN
        RAISE EXCEPTION 'Tazminat ödeme kaydı bulunamadı! id: %', p_payout_id; END IF;
    IF v_pay.insurance_claim_payout_status <> c_payout_pending THEN
        RAISE EXCEPTION 'Ödeme onay beklemiyor (durum: %)!', v_pay.insurance_claim_payout_status; END IF;
    SELECT * INTO v_claim FROM insurance_claims WHERE id = v_pay.claim_id AND institution_id = v_pay.institution_id FOR UPDATE;
    IF NOT FOUND OR v_claim.insurance_claim_status NOT IN (c_claim_approved, c_claim_partial) THEN
        RAISE EXCEPTION 'Hasar dosyası artık ödenebilir durumda değil (claim_id: %)', v_pay.claim_id; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_approved_by_user_id AND is_active)
       OR NOT fn_is_user_affiliated_with_institution(p_approved_by_user_id, v_pay.institution_id) THEN
        RAISE EXCEPTION 'Onaylayan kullanıcı sigortacı kurumun aktif çalışanı olmalıdır! user_id: %', p_approved_by_user_id; END IF;
    IF p_approved_by_user_id = v_pay.issued_by_user_id THEN
        RAISE EXCEPTION 'Ödemeyi, talebi açan kişi onaylayamaz (iki kişi kuralı)!'; END IF;
    IF p_approved_by_user_id IN (v_pay.payee_user_id, v_claim.claimant_user_id) THEN
        RAISE EXCEPTION 'Çıkar çatışması: Hak sahibi veya talep sahibi kendi tazminatını onaylayamaz!'; END IF;
    IF p_claim_expense_chart_account_id = p_wallet_chart_account_id OR (SELECT count(*) FROM chart_of_accounts
           WHERE id IN (p_claim_expense_chart_account_id, p_wallet_chart_account_id)
             AND institution_id = v_pay.institution_id AND currency = v_pay.currency AND is_active) <> 2 THEN RAISE EXCEPTION
        'GL hesapları farklı olmalı ve sigortacı kuruma ait, aktif, % para biriminde olmalı', v_pay.currency; END IF;
    SELECT id INTO v_insurer_wallet FROM wallets
    WHERE institution_id = v_pay.institution_id AND currency = v_pay.currency AND wallet_status <> 2; IF NOT FOUND THEN
        RAISE EXCEPTION 'Sigortacının % para biriminde cüzdanı yok!', v_pay.currency; END IF;
    v_payee_wallet := fn_get_or_create_user_wallet(v_pay.payee_user_id, c_wallet_user, v_pay.currency);
    SELECT o_transaction_id, o_created_at INTO v_tx_id, v_tx_at FROM fn_wallet_post_transfer(v_insurer_wallet, v_payee_wallet,
    p_approved_by_user_id, v_pay.payout_amount, v_pay.currency, c_tx_claim_payout,
        jsonb_build_object('claim_id', v_pay.claim_id, 'payout_id', p_payout_id));
    INSERT INTO journal_entries (institution_id, entry_number, journal_entry_description, reference_type, reference_id)
    VALUES (v_pay.institution_id, 'JE-CLAIM-' || upper(substr(replace(p_payout_id::text, '-', ''), 1, 16)),
        'Sigorta tazminat ödemesi (hasar ' || v_claim.claim_number || ')', c_ref_claim_payout, p_payout_id) RETURNING id INTO v_je;
    INSERT INTO journal_entry_lines (institution_id, journal_entry_id, account_id, debit_amount, credit_amount, currency, line_description)
    VALUES (v_pay.institution_id, v_je, p_claim_expense_chart_account_id, v_pay.payout_amount, 0, v_pay.currency,
        'Hasar gideri - ' || v_claim.claim_number);
    INSERT INTO journal_entry_lines (institution_id, journal_entry_id, account_id, debit_amount, credit_amount, currency, line_description)
    VALUES (v_pay.institution_id, v_je, p_wallet_chart_account_id, 0, v_pay.payout_amount, v_pay.currency,
            'Tazminat ödemesi - kurum cüzdanı çıkışı');UPDATE insurance_claim_payouts
    SET insurance_claim_payout_status = c_payout_paid, approved_by_user_id = p_approved_by_user_id,
        transaction_id = v_tx_id, transaction_created_at = v_tx_at, journal_entry_id = v_je, paid_at = CURRENT_TIMESTAMP WHERE id = p_payout_id;
    SELECT COALESCE(SUM(payout_amount), 0) INTO v_paid_total
    FROM insurance_claim_payouts WHERE claim_id = v_pay.claim_id AND insurance_claim_payout_status = c_payout_paid;
    IF v_paid_total >= v_claim.approved_amount THEN
        UPDATE insurance_claims SET insurance_claim_status = c_claim_paid, updated_at = CURRENT_TIMESTAMP
        WHERE id = v_pay.claim_id; END IF; END; $$;

COMMIT;