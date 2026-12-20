-- ============================================================================
-- 122_payroll_functions.sql
-- Bordro taslağı hazırlama (brüt, stopaj, net satırları).
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- A1) Bordro taslağı: brüt, stopaj ve net satırlarını hesaplar
CREATE OR REPLACE FUNCTION fn_prepare_payroll_run( p_institution_id INTEGER, p_branch_id UUID, p_currency SMALLINT,
    p_period_start DATE, p_period_end DATE, p_prepared_by_user_id INTEGER,
    p_salary_tax_type SMALLINT DEFAULT NULL ) RETURNS UUID AS $$ DECLARE
    c_line_gross CONSTANT SMALLINT := 0; c_line_withholding CONSTANT SMALLINT := 2;
    c_line_net CONSTANT SMALLINT := 6; v_run_id UUID; v_decimals SMALLINT; v_cur_ok BOOLEAN;
    v_inst_country SMALLINT; v_inst_active BOOLEAN; v_country SMALLINT;
    v_tax_rule_id INTEGER; v_tax_rate NUMERIC(5,4); v_tax_authority INTEGER;
    r RECORD; v_tax NUMERIC(18,8); v_net NUMERIC(18,8); v_count INTEGER := 0; BEGIN
    SELECT country_code, is_active INTO v_inst_country, v_inst_active FROM institutions WHERE id = p_institution_id;
    IF NOT FOUND OR NOT v_inst_active THEN RAISE EXCEPTION 'Kurum bulunamadı veya aktif değil: %', p_institution_id; END IF;
    IF p_branch_id IS NULL THEN v_country := v_inst_country; ELSE
        SELECT country_code INTO v_country FROM institution_branches
        WHERE id = p_branch_id AND institution_id = p_institution_id AND is_active;
        IF NOT FOUND THEN RAISE EXCEPTION 'Şube bu kuruma ait aktif bir şube değil: %', p_branch_id; END IF; END IF;
    SELECT decimal_places, (is_active AND wallet_columns_provisioned) INTO v_decimals, v_cur_ok
    FROM supported_currencies WHERE currency_code = p_currency;
    IF NOT FOUND OR NOT v_cur_ok THEN RAISE EXCEPTION 'Para birimi desteklenmiyor: %', p_currency; END IF;
    IF p_period_end < p_period_start THEN RAISE EXCEPTION 'Dönem bitişi başlangıçtan önce olamaz!'; END IF;
    IF EXISTS (SELECT 1 FROM payroll_runs WHERE institution_id = p_institution_id AND currency = p_currency
        AND period_start = p_period_start AND period_end = p_period_end
        AND branch_id IS NOT DISTINCT FROM p_branch_id AND payroll_status <> 3) THEN
        RAISE EXCEPTION 'Bu dönem için zaten bordro mevcut (kurum: %, dönem: % - %)',
        p_institution_id, p_period_start, p_period_end; END IF;
    IF p_salary_tax_type IS NOT NULL THEN
        SELECT id, tax_rate, tax_authority_id INTO v_tax_rule_id, v_tax_rate, v_tax_authority
        FROM tax_rates_and_rules WHERE country_code = v_country AND tax_type = p_salary_tax_type
          AND is_withholding AND is_active
          AND effective_from <= p_period_end AND (effective_until IS NULL OR effective_until >= p_period_end)
        ORDER BY effective_from DESC LIMIT 1; IF NOT FOUND OR v_tax_authority IS NULL THEN
            RAISE EXCEPTION 'Geçerli stopaj kuralı bulunamadı (ülke: %, tür: %)', v_country, p_salary_tax_type; END IF; END IF;
    INSERT INTO payroll_runs (institution_id, branch_id, currency, period_start, period_end, prepared_by_user_id)
    VALUES (p_institution_id, p_branch_id, p_currency, p_period_start, p_period_end, p_prepared_by_user_id)
    RETURNING id INTO v_run_id; FOR r IN SELECT id AS position_id, monthly_salary FROM worker_institution_positions
        WHERE institution_id = p_institution_id AND branch_id IS NOT DISTINCT FROM p_branch_id AND currency = p_currency
          AND is_active AND monthly_salary > 0 AND started_at::date <= p_period_end ORDER BY id LOOP
        v_tax := CASE WHEN v_tax_rule_id IS NULL THEN 0 ELSE ROUND(r.monthly_salary * v_tax_rate, v_decimals) END;
        v_net := r.monthly_salary - v_tax; IF v_net <= 0 THEN
            RAISE EXCEPTION 'Net maaş sıfır veya negatif (pozisyon: %)', r.position_id; END IF;
        INSERT INTO payroll_lines (institution_id, payroll_run_id, position_id, line_type, amount, description)
        VALUES (p_institution_id, v_run_id, r.position_id, c_line_gross, r.monthly_salary, 'Brüt maaş'); IF v_tax > 0 THEN
        INSERT INTO payroll_lines (institution_id, payroll_run_id, position_id, line_type, amount, tax_rate_rule_id, description)
        VALUES (p_institution_id, v_run_id, r.position_id, c_line_withholding, v_tax, v_tax_rule_id, 'Maaş stopajı'); END IF;
        INSERT INTO payroll_lines (institution_id, payroll_run_id, position_id, line_type, amount, description)
        VALUES (p_institution_id, v_run_id, r.position_id, c_line_net, v_net, 'Net ödeme'); v_count := v_count + 1; END LOOP;
    IF v_count = 0 THEN RAISE EXCEPTION 'Bu dönem için ödenecek aktif maaşlı pozisyon bulunamadı (kurum: %)', p_institution_id;
    END IF; RETURN v_run_id; END; $$ LANGUAGE plpgsql;

COMMIT;