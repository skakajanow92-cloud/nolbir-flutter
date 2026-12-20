-- ============================================================================
-- 201_payroll_procedures.sql
-- Bordro onaylama ve ödeme (yevmiye + stopaj tahakkuku ile).
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Onay (hazırlayandan farklı kişi)
CREATE OR REPLACE PROCEDURE sp_approve_payroll_run(p_run_id UUID, p_approved_by_user_id INTEGER)
    LANGUAGE plpgsql AS $$ DECLARE c_pr_pending  CONSTANT SMALLINT := 0; c_pr_approved CONSTANT SMALLINT := 1;
    v_run payroll_runs%ROWTYPE; BEGIN SELECT * INTO v_run FROM payroll_runs WHERE id = p_run_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Bordro bulunamadı: %', p_run_id; END IF;
    IF v_run.payroll_status <> c_pr_pending THEN RAISE EXCEPTION 'Bordro onay beklemiyor (durum: %)', v_run.payroll_status;
    END IF; IF v_run.prepared_by_user_id = p_approved_by_user_id THEN
        RAISE EXCEPTION 'Bordroyu hazırlayan kişi onaylayamaz!'; END IF;
    IF NOT EXISTS (SELECT 1 FROM payroll_lines WHERE payroll_run_id = p_run_id) THEN
        RAISE EXCEPTION 'Bordroda satır yok: %', p_run_id; END IF; UPDATE payroll_runs
    SET payroll_status = c_pr_approved, approved_by_user_id = p_approved_by_user_id, approved_at = CURRENT_TIMESTAMP
    WHERE id = p_run_id; END; $$;

-- Ödeme: kurum cüzdanından çalışan cüzdanlarına, yevmiye ve stopaj tahakkukuyla
CREATE OR REPLACE PROCEDURE sp_pay_payroll_run( p_run_id UUID, p_executed_by_user_id INTEGER,
    p_expense_account_id INTEGER, p_wallet_account_id INTEGER ) LANGUAGE plpgsql AS $$ DECLARE
    c_pr_approved CONSTANT SMALLINT := 1; c_pr_paid CONSTANT SMALLINT := 2; c_wallet_worker CONSTANT SMALLINT := 2;
    c_line_gross CONSTANT SMALLINT := 0; c_line_withholding  CONSTANT SMALLINT := 2; c_line_net CONSTANT SMALLINT := 6;
    c_tx_payroll CONSTANT SMALLINT := 7;  c_ref_payroll CONSTANT SMALLINT := 11;  v_run payroll_runs%ROWTYPE;
    v_inst_wallet UUID; v_je_id UUID; v_worker_wallet UUID; v_tx_id UUID; v_tx_at TIMESTAMP WITH TIME ZONE;
    v_tax_acct UUID; v_tax_chart INTEGER; v_accrual UUID;
    v_gross_total NUMERIC(18,8) := 0; v_net_total NUMERIC(18,8) := 0; v_tax_total NUMERIC(18,8) := 0;
    r RECORD; BEGIN SELECT * INTO v_run FROM payroll_runs WHERE id = p_run_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Bordro bulunamadı: %', p_run_id; END IF;
    IF v_run.payroll_status <> c_pr_approved OR v_run.approved_by_user_id IS NULL THEN
        RAISE EXCEPTION 'Bordro onaylı değil, ödenemez (durum: %)', v_run.payroll_status; END IF;
    IF (SELECT count(*) FROM chart_of_accounts WHERE id IN (p_expense_account_id, p_wallet_account_id)
           AND institution_id = v_run.institution_id AND currency = v_run.currency AND is_active) <> 2 THEN
        RAISE EXCEPTION 'Gider/cüzdan hesabı bu kuruma ait aktif ve % para biriminde olmalı', v_run.currency;
    END IF; SELECT id INTO v_inst_wallet FROM wallets
    WHERE institution_id = v_run.institution_id AND currency = v_run.currency AND wallet_status <> 2;
    IF NOT FOUND THEN RAISE EXCEPTION 'Kurumun % para biriminde cüzdanı yok', v_run.currency; END IF;
    INSERT INTO journal_entries (institution_id, entry_number, journal_entry_description, reference_type, reference_id)
    VALUES (v_run.institution_id, 'JE-PAY-' || upper(substr(replace(p_run_id::text, '-', ''), 1, 16)),
        'Dönemsel maaş ödemesi (' || v_run.period_start || ' - ' || v_run.period_end || ')', c_ref_payroll, p_run_id)
    RETURNING id INTO v_je_id; FOR r IN SELECT n.id AS net_line_id, n.amount AS net_amount, p.user_id,
        g.amount AS gross_amount, t.id AS tax_line_id, t.amount AS tax_amount, t.tax_rate_rule_id
        FROM payroll_lines n JOIN worker_institution_positions p ON p.id = n.position_id
        JOIN payroll_lines g ON g.payroll_run_id = n.payroll_run_id AND g.position_id = n.position_id AND g.line_type = c_line_gross
        LEFT JOIN payroll_lines t ON t.payroll_run_id = n.payroll_run_id AND t.position_id = n.position_id AND t.line_type = c_line_withholding
        WHERE n.payroll_run_id = p_run_id AND n.line_type = c_line_net AND n.transaction_id IS NULL ORDER BY n.id LOOP
        v_worker_wallet := fn_get_or_create_user_wallet(r.user_id, c_wallet_worker, v_run.currency);
        SELECT o_transaction_id, o_created_at INTO v_tx_id, v_tx_at
        FROM fn_wallet_post_transfer(v_inst_wallet, v_worker_wallet, p_executed_by_user_id,
        r.net_amount, v_run.currency, c_tx_payroll, jsonb_build_object('payroll_run_id', p_run_id, 'payroll_line_id',
        r.net_line_id)); UPDATE payroll_lines SET transaction_id = v_tx_id, transaction_created_at = v_tx_at WHERE id = r.net_line_id;
        IF r.tax_line_id IS NOT NULL THEN SELECT a.id, a.chart_account_id INTO v_tax_acct, v_tax_chart
            FROM tax_rates_and_rules tr JOIN institution_government_tax_accounts a
              ON a.government_tax_authority_id = tr.tax_authority_id
             AND a.institution_id = v_run.institution_id AND a.currency = v_run.currency AND a.is_active
            WHERE tr.id = r.tax_rate_rule_id FOR UPDATE OF a; IF NOT FOUND THEN
                RAISE EXCEPTION 'Kurumun bu vergi dairesinde % para biriminde vergi hesabı yok', v_run.currency; END IF;
            INSERT INTO tax_accruals (institution_government_tax_account_id, tax_rate_rule_id, branch_id, accrual_kind,
                 transaction_id, transaction_created_at, base_amount, tax_amount, currency, journal_entry_id)
            VALUES (v_tax_acct, r.tax_rate_rule_id, v_run.branch_id, 0,
            v_tx_id, v_tx_at, r.gross_amount, r.tax_amount, v_run.currency, v_je_id)
            RETURNING id INTO v_accrual; UPDATE payroll_lines SET tax_accrual_id = v_accrual WHERE id = r.tax_line_id;
            INSERT INTO journal_entry_lines (institution_id, journal_entry_id, account_id, debit_amount, credit_amount, currency, line_description)
            VALUES (v_run.institution_id, v_je_id, v_tax_chart, 0, r.tax_amount, v_run.currency, 'Maaş stopajı - ödenecek vergi');
            v_tax_total := v_tax_total + r.tax_amount; END IF;
        v_gross_total := v_gross_total + r.gross_amount; v_net_total   := v_net_total + r.net_amount; END LOOP;
    IF v_net_total = 0 THEN RAISE EXCEPTION 'Ödenecek net maaş satırı bulunamadı (bordro: %)', p_run_id; END IF;
    IF v_gross_total <> v_net_total + v_tax_total THEN
        RAISE EXCEPTION 'Bordro tutarsız: brüt % <> net % + vergi %', v_gross_total, v_net_total, v_tax_total; END IF;
    INSERT INTO journal_entry_lines (institution_id, journal_entry_id, account_id, debit_amount, credit_amount, currency, line_description)
    VALUES (v_run.institution_id, v_je_id, p_expense_account_id, v_gross_total, 0, v_run.currency, 'Maaş gideri');
    INSERT INTO journal_entry_lines (institution_id, journal_entry_id, account_id, debit_amount, credit_amount, currency, line_description)
    VALUES (v_run.institution_id, v_je_id, p_wallet_account_id, 0, v_net_total, v_run.currency, 'Net maaş ödemesi (kurum cüzdanı)');
    UPDATE payroll_runs SET payroll_status = c_pr_paid, paid_at = CURRENT_TIMESTAMP WHERE id = p_run_id; END; $$;

COMMIT;