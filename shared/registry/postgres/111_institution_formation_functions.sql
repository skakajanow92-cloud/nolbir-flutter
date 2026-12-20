-- ============================================================================
-- 111_institution_formation_functions.sql
-- Kurum kuruluş başvurusu açma ve iç/dış onay provision adımları,
-- kuruluş setup yardımcıları (lisans, hesap planı, banka, vergi, sermaye,
-- yevmiye, maddi varlık).
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

CREATE OR REPLACE FUNCTION fn_open_institution_formation_application( p_formation_app_id UUID, p_applicant_user_id INTEGER,
    p_partners JSONB, p_valid_days INTEGER DEFAULT 30 ) RETURNS UUID AS $$ DECLARE c_apt_formation CONSTANT SMALLINT := 0;
    c_role_user CONSTANT SMALLINT := 0; v_approval UUID; v_voters INTEGER; r_partner RECORD; BEGIN
    INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold, request_data, expires_at) VALUES
        (p_applicant_user_id, c_role_user, c_apt_formation, 1.0000, jsonb_build_object(
             'institution_formation_application_id', p_formation_app_id, 'partners', p_partners ),
         CURRENT_TIMESTAMP + make_interval(days => p_valid_days)) RETURNING id INTO v_approval;
    FOR r_partner IN SELECT * FROM jsonb_to_recordset(p_partners) AS x(user_id INTEGER) LOOP INSERT INTO approval_eligible_voters
            (approval_id, voter_id, voter_type, vote_weight) VALUES (v_approval, r_partner.user_id, 0, 1.0000); END LOOP;
    SELECT count(*) INTO v_voters FROM approval_eligible_voters WHERE approval_id = v_approval;
    UPDATE approvals SET total_weight = v_voters WHERE id = v_approval;
    UPDATE institution_formation_applications SET internal_approval_id = v_approval WHERE id = p_formation_app_id;
    RETURN v_approval; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_provision_institution_formation_internal( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    c_apt_platform_approval CONSTANT SMALLINT := 14; c_role_user CONSTANT SMALLINT := 0; v_formation_app_id UUID;
    v_formation_app institution_formation_applications%ROWTYPE; v_platform_inst_id INTEGER; v_external_approval UUID;
    v_voters INTEGER; BEGIN
    SELECT (request_data->>'institution_formation_application_id')::uuid INTO v_formation_app_id FROM approvals WHERE id = p_approval_id;
    SELECT * INTO v_formation_app FROM institution_formation_applications WHERE id = v_formation_app_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Formation application bulunamadı: %', v_formation_app_id; END IF;
    SELECT i.id INTO v_platform_inst_id FROM institutions i JOIN institution_licenses l ON l.institution_id = i.id
        WHERE l.license_type = 0 AND l.license_status = 0 AND i.is_active LIMIT 1;
    IF v_platform_inst_id IS NULL THEN RAISE EXCEPTION 'Platform kurumu yok'; END IF;
    INSERT INTO approvals (requester_root_id, requester_role, approval_type, approval_threshold, request_data, expires_at) VALUES
        (v_formation_app.applicant_user_id, c_role_user, c_apt_platform_approval, 0.5000, jsonb_build_object(
            'institution_formation_application_id', v_formation_app_id, 'internal_approval_id', p_approval_id ),
        CURRENT_TIMESTAMP + INTERVAL '14 days') RETURNING id INTO v_external_approval;
    INSERT INTO approval_eligible_voters (approval_id, voter_id, voter_type, vote_weight) SELECT v_external_approval, s.user_id, 0, 1.0000
        FROM institution_shareholders s WHERE s.institution_id = v_platform_inst_id AND s.is_active AND s.board_member;
    SELECT count(*) INTO v_voters FROM approval_eligible_voters WHERE approval_id = v_external_approval;
    UPDATE approvals SET total_weight = v_voters WHERE id = v_external_approval;
    UPDATE institution_formation_applications SET external_approval_id = v_external_approval
        WHERE id = v_formation_app_id; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_provision_institution_formation_external( p_approval_id UUID ) RETURNS VOID AS $$ DECLARE
    v_formation_app_id UUID; v_formation_app institution_formation_applications%ROWTYPE; v_platform_inst_id INTEGER;
    v_platform_reviewer_id INTEGER; v_inst_id INTEGER; BEGIN
    SELECT (request_data->>'institution_formation_application_id')::uuid INTO v_formation_app_id FROM approvals
        WHERE id = p_approval_id; SELECT * INTO v_formation_app FROM institution_formation_applications
        WHERE id = v_formation_app_id FOR UPDATE; IF NOT FOUND THEN
        RAISE EXCEPTION 'Formation application bulunamadı: %', v_formation_app_id; END IF;
    IF v_formation_app.institution_formation_application_status <> 0 THEN
        RAISE EXCEPTION 'Formation application zaten sonuçlanmış (durum: %)',
            v_formation_app.institution_formation_application_status; END IF;
    SELECT i.id INTO v_platform_inst_id FROM institutions i JOIN institution_licenses l ON l.institution_id = i.id
        WHERE l.license_type = 0 AND l.license_status = 0 AND i.is_active LIMIT 1;
    IF v_platform_inst_id IS NULL THEN RAISE EXCEPTION 'Platform kurumu yok'; END IF;
    SELECT voter_id INTO v_platform_reviewer_id FROM approval_votes WHERE approval_id = p_approval_id
        AND vote = true ORDER BY voted_at LIMIT 1; IF v_platform_reviewer_id IS NULL THEN
        v_platform_reviewer_id := v_formation_app.applicant_user_id; END IF;
    v_inst_id := fn_approve_institution_formation( v_formation_app_id, v_platform_reviewer_id, v_platform_inst_id,
        v_formation_app.currency_code );
    PERFORM fn_setup_formation_licenses( v_inst_id, v_formation_app_id, v_platform_reviewer_id );
    PERFORM fn_setup_formation_chart( v_inst_id, v_formation_app.currency_code );
    PERFORM fn_setup_formation_banks( v_inst_id, v_formation_app_id, v_platform_reviewer_id );
    PERFORM fn_setup_formation_tax_accounts( v_inst_id, v_formation_app.currency_code );
    PERFORM fn_setup_formation_capital( v_inst_id, v_formation_app_id, v_formation_app.currency_code, v_platform_reviewer_id );
    PERFORM fn_setup_formation_journal( v_inst_id, v_formation_app_id, v_formation_app.currency_code );
    PERFORM fn_setup_formation_fixed_assets( v_inst_id, v_formation_app_id, v_platform_reviewer_id, v_formation_app.currency_code );
    INSERT INTO institution_domain_reputations (institution_id, category_code, total_rating_count, average_score,
        compliance_score, updated_at) VALUES (v_inst_id, 0, 0, 5.00, 100.00, CURRENT_TIMESTAMP)
        ON CONFLICT (institution_id, category_code) DO NOTHING;
    UPDATE institution_formation_applications SET institution_formation_application_status = 1,
        reviewed_by_user_id = v_platform_reviewer_id, reviewed_at = CURRENT_TIMESTAMP, created_institution_id = v_inst_id
        WHERE id = v_formation_app_id; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_setup_formation_licenses( p_inst_id INTEGER, p_formation_app_id UUID, p_granted_by INTEGER)
    RETURNS VOID AS $$ DECLARE v_licenses SMALLINT[]; v_lic SMALLINT; BEGIN SELECT licenses INTO v_licenses
        FROM institution_formation_applications WHERE id = p_formation_app_id;
    IF v_licenses IS NULL OR array_length(v_licenses, 1) = 0 THEN RETURN; END IF;
    FOREACH v_lic IN ARRAY v_licenses LOOP
        INSERT INTO institution_licenses (institution_id, license_type, is_exclusive, country_code,
             license_status, valid_from, granted_by_user_id, notes)
        SELECT p_inst_id, v_lic, lt.is_exclusive, NULL, 0::smallint, CURRENT_DATE, p_granted_by, 'Formation approval'
            FROM license_types lt WHERE lt.license_type = v_lic ON CONFLICT DO NOTHING;
    END LOOP; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_setup_formation_chart( p_inst_id INTEGER, p_currency SMALLINT ) RETURNS VOID AS $$ DECLARE
    v_chart CONSTANT TEXT[][] := ARRAY[ ['1000','Kassa / Nakit','0'], ['1010','Bankadaky hasap / Bank Account','0'],
        ['1020','Harytlar we hyzmatlar / Inventory','0'], ['1030','Esasy serişdeler / Fixed Assets','0'],
        ['1040','Debitor bergiler / AR','0'], ['2000','Kreditor bergiler / AP','1'],
        ['2010','Salgyt bergileri / Tax Payable','1'], ['2020','Iş haky bergileri / Payroll Payable','1'],
        ['3000','Maýa / Capital','2'], ['3010','Paýlanmadyk girdeji / Retained Earnings','2'],
        ['4000','Satuvdan girdeji / Sales Revenue','3'], ['4010','Hyzmat girdejisi / Service Revenue','3'],
        ['5000','Iş haky harajatlary / Payroll Expense','4'], ['5010','Ijarä harajatlary / Rent Expense','4'],
        ['5020','Salgyt harajatlary / Tax Expense','4'], ['5030','Beýleki harajatlary / Other Expenses','4']];
    i INTEGER; BEGIN FOR i IN 1..array_length(v_chart, 1) LOOP INSERT INTO chart_of_accounts
            (institution_id, account_code, account_name, account_category, currency, is_active) VALUES
            (p_inst_id, v_chart[i][1], v_chart[i][2], v_chart[i][3]::smallint, p_currency, true)
        ON CONFLICT (institution_id, account_code) DO NOTHING; END LOOP; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_setup_formation_banks( p_inst_id INTEGER, p_formation_app_id UUID, p_created_by INTEGER )
    RETURNS VOID AS $$ DECLARE v_country SMALLINT; v_inst_name VARCHAR(150); v_banks JSONB; v_ba JSONB;
    v_pb_id INTEGER; v_ba_cur SMALLINT; v_ba_role SMALLINT; v_ba_balance NUMERIC(18,8);
    v_account_code VARCHAR(30); v_iban VARCHAR(64); BEGIN SELECT country_code, institution_name, partner_banks, bank_accounts
      INTO v_country, v_inst_name, v_banks, v_ba FROM institution_formation_applications WHERE id = p_formation_app_id;
    IF v_banks IS NOT NULL AND jsonb_array_length(v_banks) > 0 THEN
        FOR v_pb_id IN SELECT (value->>'licensed_bank_id')::int FROM jsonb_array_elements(v_banks) LOOP DECLARE
            v_lb licensed_banks%ROWTYPE; BEGIN SELECT * INTO v_lb FROM licensed_banks WHERE id = v_pb_id AND is_active;
            IF FOUND THEN INSERT INTO partner_banks (contracting_institution_id, bank_name, country_code,
                bank_license_number, bank_license_type, licensed_bank_id, agreement_media_id,
                    partner_bank_status, valid_from, created_by_user_id) VALUES (p_inst_id, v_lb.bank_name, v_lb.country_code,
                        v_lb.bank_license_number, v_lb.bank_license_type, v_lb.id, NULL, 0::smallint, CURRENT_DATE, p_created_by)
                    ON CONFLICT (contracting_institution_id, country_code, bank_license_number) DO NOTHING;
                END IF; END; END LOOP; END IF;
    IF v_ba IS NOT NULL AND jsonb_array_length(v_ba) > 0 THEN
        FOR v_ba IN SELECT * FROM jsonb_array_elements(v_ba) LOOP v_ba_cur := COALESCE((v_ba->>'currency_code')::smallint, 4);
            v_ba_role := COALESCE((v_ba->>'account_role')::smallint, 2); v_ba_balance := COALESCE((v_ba->>'initial_balance')::numeric, 0);
            v_account_code := 'RWA-' || p_inst_id || '-' || v_ba_cur; v_iban := 'TM-TEST-' || p_inst_id || '-' || v_ba_cur;
            SELECT id INTO v_pb_id FROM partner_banks WHERE contracting_institution_id = p_inst_id ORDER BY id LIMIT 1;
            IF v_pb_id IS NOT NULL THEN
                INSERT INTO real_world_accounts (owner_institution_id, partner_bank_id, account_code, account_name,
                    account_type, account_role, country_code, bank_name, iban_or_account_no, account_holder_name, currency,
                    current_balance, verification_status, verified_by_user_id, verified_at, is_active) VALUES
                    (p_inst_id, v_pb_id, v_account_code, 'Kurum banka hesabı (' || v_ba_cur || ')',
                    0::smallint, v_ba_role, v_country, 'Genesis Bank', v_iban, v_inst_name, v_ba_cur,
                    v_ba_balance, 1::smallint, p_created_by, CURRENT_TIMESTAMP, true)
                ON CONFLICT (owner_institution_id, account_code) DO NOTHING; END IF; END LOOP; END IF;
    UPDATE chart_of_accounts SET real_world_account_id = ( SELECT id FROM real_world_accounts
        WHERE owner_institution_id = p_inst_id AND currency = (SELECT currency_code FROM institution_formation_applications
        WHERE id = p_formation_app_id) AND is_active LIMIT 1 ), updated_at = CURRENT_TIMESTAMP WHERE institution_id = p_inst_id
    AND account_code = '1010' AND real_world_account_id IS NULL; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_setup_formation_tax_accounts( p_inst_id INTEGER, p_currency SMALLINT ) RETURNS VOID AS $$ DECLARE
    v_country SMALLINT; v_auth_id INTEGER; v_chart_id INTEGER; BEGIN SELECT country_code INTO v_country
        FROM institutions WHERE id = p_inst_id; SELECT id INTO v_auth_id FROM government_tax_authorities
            WHERE country_code = v_country AND is_active AND accepted_currency = p_currency LIMIT 1;
    IF v_auth_id IS NULL THEN RETURN; END IF;
    SELECT id INTO v_chart_id FROM chart_of_accounts WHERE institution_id = p_inst_id AND account_code = '2010'
        AND currency = p_currency LIMIT 1; IF v_chart_id IS NOT NULL THEN PERFORM fn_provision_tax_account(
            p_inst_id, v_auth_id, p_currency, v_chart_id ); END IF; END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_setup_formation_capital( p_inst_id INTEGER, p_formation_app_id UUID, p_currency SMALLINT,
    p_reviewer_id INTEGER) RETURNS VOID AS $$ DECLARE v_partners JSONB; v_p JSONB; v_user_id INTEGER; v_contrib_pct NUMERIC;
    v_balance NUMERIC(18,8); v_contribution NUMERIC(18,8); v_user_wallet UUID; v_inst_wallet UUID; v_tx_id UUID;
    v_tx_at TIMESTAMPTZ; v_contrib_id UUID; v_total NUMERIC(18,8) := 0; v_contributions RECORD; v_assigned_share NUMERIC(9,8) := 0;
    v_bootstrap_partners JSONB := '[]'::jsonb; v_idx INTEGER := 0; v_count INTEGER;
    v_share NUMERIC(9,8); BEGIN SELECT partners INTO v_partners FROM institution_formation_applications WHERE id = p_formation_app_id;
    SELECT id INTO v_inst_wallet FROM wallets WHERE institution_id = p_inst_id AND currency = p_currency
        AND wallet_status <> 2 LIMIT 1; IF v_inst_wallet IS NULL THEN
            RAISE EXCEPTION 'Kurum cüzdanı yok (inst: %, cur: %)', p_inst_id, p_currency; END IF;
    UPDATE wallet_holds SET wallet_hold_status = 2, resolved_at = CURRENT_TIMESTAMP
        WHERE reference_id = p_formation_app_id AND reference_type = 4 AND wallet_hold_status = 0;
    FOR v_p IN SELECT * FROM jsonb_array_elements(v_partners) LOOP
        v_user_id := (v_p->>'user_id')::int; v_contrib_pct := (v_p->>'contribution_percentage')::numeric;
        SELECT fn_get_or_create_user_wallet(v_user_id, 0::smallint, p_currency) INTO v_user_wallet;
        SELECT balance INTO v_balance FROM wallets WHERE id = v_user_wallet;
        v_contribution := ROUND(COALESCE(v_balance, 0) * v_contrib_pct, 8); IF v_contribution <= 0
        THEN RAISE EXCEPTION 'Ortak % için katkı 0 (bakiye: %, yüzde: %)', v_user_id, v_balance, v_contrib_pct; END IF;
        SELECT o_transaction_id, o_created_at INTO v_tx_id, v_tx_at FROM fn_wallet_post_transfer(
            v_user_wallet, v_inst_wallet, v_user_id, v_contribution, p_currency, 20::smallint,
            jsonb_build_object('formation_application_id', p_formation_app_id, 'institution_id', p_inst_id) );
        INSERT INTO institution_capital_contributions (institution_id, contributor_user_id, contribution_type, cash_amount,
            cash_currency, contribution_value, valuation_currency, institution_capital_contribution_status, resolution_notes)
        VALUES (p_inst_id, v_user_id, 0::smallint, v_contribution, p_currency,
            v_contribution, p_currency, 1::smallint, 'Formation capital') RETURNING id INTO v_contrib_id;
        v_total := v_total + v_contribution; END LOOP;
    IF v_total <= 0 THEN RAISE EXCEPTION 'Kuruluş sermayesi 0'; END IF;
    v_count := jsonb_array_length(v_partners); FOR v_p IN SELECT * FROM jsonb_array_elements(v_partners) LOOP
        v_idx := v_idx + 1; v_user_id := (v_p->>'user_id')::int;
        SELECT cash_amount INTO v_contribution FROM institution_capital_contributions WHERE institution_id = p_inst_id
            AND contributor_user_id = v_user_id AND institution_capital_contribution_status = 1 ORDER BY id DESC LIMIT 1;
        IF v_idx = v_count THEN v_share := ROUND(1.0 - v_assigned_share, 8); ELSE v_share := ROUND(v_contribution / v_total, 8);
            v_assigned_share := v_assigned_share + v_share; END IF;
        v_bootstrap_partners := v_bootstrap_partners || jsonb_build_array(jsonb_build_object(
            'user_id', v_user_id, 'share_percentage', v_share, 'position_type', COALESCE((v_p->>'position_type')::smallint, 2),
            'board_member', COALESCE((v_p->>'board_member')::boolean, true) )); END LOOP;
    PERFORM fn_bootstrap_institution_founder_v2(p_inst_id, v_bootstrap_partners); END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_setup_formation_journal( p_inst_id INTEGER, p_formation_app_id UUID,
    p_currency SMALLINT ) RETURNS VOID AS $$ DECLARE v_total NUMERIC(18,8); v_bank_acc INTEGER;
    v_cap_acc INTEGER; v_je_id UUID; BEGIN SELECT COALESCE(SUM(cash_amount), 0) INTO v_total
        FROM institution_capital_contributions WHERE institution_id = p_inst_id
        AND institution_capital_contribution_status = 1; IF v_total <= 0 THEN RETURN; END IF;
    SELECT id INTO v_bank_acc FROM chart_of_accounts WHERE institution_id = p_inst_id AND account_code = '1010'
    AND currency = p_currency LIMIT 1; SELECT id INTO v_cap_acc FROM chart_of_accounts
        WHERE institution_id = p_inst_id AND account_code = '3000' AND currency = p_currency LIMIT 1;
    IF v_bank_acc IS NULL OR v_cap_acc IS NULL THEN RAISE EXCEPTION 'Hesap planı eksik (1010 veya 3000)'; END IF;
    INSERT INTO journal_entries (institution_id, entry_number, journal_entry_description,
        reference_type, reference_id, journal_entry_status) VALUES
        (p_inst_id, 'JE-FORM-' || upper(substr(replace(p_formation_app_id::text, '-', ''), 1, 16)),
        'Kuruluş sermayesi', 20::smallint, p_formation_app_id, 1::smallint) RETURNING id INTO v_je_id;
    INSERT INTO journal_entry_lines (institution_id, journal_entry_id, account_id, debit_amount, credit_amount,
        currency, line_description) VALUES (p_inst_id, v_je_id, v_bank_acc, v_total, 0, p_currency, 'Banka sermaye girişi');
    INSERT INTO journal_entry_lines (institution_id, journal_entry_id, account_id, debit_amount, credit_amount,  currency, line_description)
        VALUES (p_inst_id, v_je_id, v_cap_acc, 0, v_total, p_currency, 'Ödenmiş sermaye'); END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fn_setup_formation_fixed_assets( p_inst_id INTEGER, p_formation_app_id UUID, p_registered_by INTEGER,
    p_currency SMALLINT ) RETURNS VOID AS $$ DECLARE v_assets JSONB; v_a JSONB; BEGIN SELECT fixed_assets INTO v_assets
        FROM institution_formation_applications WHERE id = p_formation_app_id;
    IF v_assets IS NULL OR jsonb_array_length(v_assets) = 0 THEN RETURN; END IF;
    FOR v_a IN SELECT * FROM jsonb_array_elements(v_assets) LOOP INSERT INTO fixed_assets
        (owner_institution_id, owner_user_id, asset_type, asset_name, description, acquisition_value, acquisition_currency,
        acquisition_date, current_book_value, fixed_asset_status, is_active, registered_by_user_id) VALUES (p_inst_id, NULL,
            COALESCE((v_a->>'asset_type')::smallint, 0), v_a->>'asset_name', v_a->>'description',
            (v_a->>'acquisition_value')::numeric, COALESCE((v_a->>'currency_code')::smallint, p_currency),
            (v_a->>'acquisition_date')::date, (v_a->>'acquisition_value')::numeric, 0::smallint, true, p_registered_by)
        ON CONFLICT DO NOTHING; END LOOP; END; $$ LANGUAGE plpgsql;

COMMIT;