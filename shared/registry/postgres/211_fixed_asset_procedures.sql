-- ============================================================================
-- 211_fixed_asset_procedures.sql
-- Maddi varlık elden çıkarma ve kuruluş sermayesi kaydı.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- ELDEN ÇIKARMA (fiziksel silme yok, yalnızca durum değişir)
CREATE OR REPLACE PROCEDURE sp_dispose_fixed_asset( p_fixed_asset_id UUID,
    p_disposal_status SMALLINT, p_disposal_reason TEXT, p_recorded_by_user_id INTEGER ) LANGUAGE plpgsql AS $$ DECLARE
    c_contrib_pending   CONSTANT SMALLINT := 0;
    c_pol_first_pending CONSTANT SMALLINT := 0;
    c_pol_active CONSTANT SMALLINT := 1; c_pol_overdue CONSTANT SMALLINT := 2; c_listing_approved  CONSTANT SMALLINT := 1;
    v_asset fixed_assets%ROWTYPE; v_msg TEXT := ''; v_n INTEGER; BEGIN IF p_disposal_status NOT IN (2, 3, 4) THEN RAISE EXCEPTION
        'Geçersiz elden çıkarma durumu: %. Yalnızca 2 (satıldı), 3 (hurda), 4 (hasar/kayıp) olabilir.', p_disposal_status; END IF;
    IF COALESCE(btrim(p_disposal_reason), '') = '' THEN RAISE EXCEPTION 'Elden çıkarma gerekçesi zorunludur.'; END IF;
    SELECT * INTO v_asset FROM fixed_assets WHERE id = p_fixed_asset_id FOR UPDATE; IF NOT FOUND OR
    NOT v_asset.is_active THEN RAISE EXCEPTION 'Varlık bulunamadı veya zaten elden çıkarılmış: %', p_fixed_asset_id; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_recorded_by_user_id AND is_active) THEN
        RAISE EXCEPTION 'İşlemi yapan kullanıcı bulunamadı veya aktif değil: %', p_recorded_by_user_id; END IF;
    IF v_asset.owner_institution_id IS NOT NULL THEN IF NOT EXISTS (SELECT 1 FROM institution_shareholders
        WHERE institution_id = v_asset.owner_institution_id AND user_id = p_recorded_by_user_id
        AND is_active AND board_member) THEN RAISE EXCEPTION
            'Kurum varlığını yalnızca kurumun aktif yönetim kurulu üyeleri elden çıkarabilir! user_id: %',
            p_recorded_by_user_id; END IF; ELSIF v_asset.owner_user_id <> p_recorded_by_user_id THEN
        RAISE EXCEPTION 'Kişisel varlığı yalnızca sahibi elden çıkarabilir!'; END IF;
    SELECT count(*) INTO v_n FROM institution_capital_contributions
    WHERE fixed_asset_id = p_fixed_asset_id AND institution_capital_contribution_status = c_contrib_pending;
    IF v_n > 0 THEN v_msg := v_msg || format('%s bekleyen sermaye katkısı; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM insurance_policies WHERE insured_fixed_asset_id = p_fixed_asset_id
      AND insurance_policy_status IN (c_pol_first_pending, c_pol_active, c_pol_overdue);
    IF v_n > 0 THEN v_msg := v_msg || format('%s yürürlükte sigorta poliçesi; ', v_n); END IF;
    SELECT count(*) INTO v_n FROM real_estate_listing_details d JOIN listings l ON l.id = d.listing_id
    WHERE d.fixed_asset_id = p_fixed_asset_id AND l.is_active AND l.listing_status = c_listing_approved;
    IF v_n > 0 THEN v_msg := v_msg || format('%s yayındaki gayrimenkul ilanı; ', v_n); END IF;
    IF v_msg <> '' THEN RAISE EXCEPTION  'Varlık elden çıkarılamaz (fixed_asset_id: %): %',
    p_fixed_asset_id, rtrim(v_msg, '; '); END IF; UPDATE fixed_assets SET fixed_asset_status = p_disposal_status,
        disposal_reason = p_disposal_reason, disposed_at = CURRENT_TIMESTAMP, is_active = false, updated_at = CURRENT_TIMESTAMP
    WHERE id = p_fixed_asset_id; END; $$;

-- KURULUŞ SERMAYESİ (tek aktif ortak = kurucu)
CREATE OR REPLACE PROCEDURE sp_record_founding_contribution( p_institution_id INTEGER, p_contributor_user_id INTEGER,
    p_contribution_type SMALLINT,
    p_cash_amount NUMERIC(18, 8) DEFAULT NULL, p_fixed_asset_id UUID DEFAULT NULL,
    p_valuation_id UUID DEFAULT NULL ) LANGUAGE plpgsql AS $$ DECLARE
    c_contrib_cash CONSTANT SMALLINT := 0; c_contrib_asset CONSTANT SMALLINT := 1; c_contrib_active  CONSTANT SMALLINT := 1;
    c_wallet_user CONSTANT SMALLINT := 0; c_tx_capital CONSTANT SMALLINT := 20; v_inst institutions%ROWTYPE;
    v_decimals SMALLINT; v_user_wallet UUID; v_inst_wallet UUID; v_val_amt NUMERIC(18, 8); v_val_cur SMALLINT;
    v_val_asset UUID; v_value NUMERIC(18, 8); BEGIN SELECT * INTO v_inst FROM institutions
    WHERE id = p_institution_id FOR UPDATE; IF NOT FOUND OR NOT v_inst.is_active THEN
        RAISE EXCEPTION 'Kurum bulunamadı veya aktif değil: %', p_institution_id; END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_contributor_user_id AND is_active) THEN
        RAISE EXCEPTION 'Katkı sahibi kullanıcı bulunamadı veya aktif değil: %', p_contributor_user_id; END IF;
    IF (SELECT count(*) FROM institution_shareholders WHERE institution_id = p_institution_id AND is_active) <> 1
       OR NOT EXISTS (SELECT 1 FROM institution_shareholders WHERE institution_id = p_institution_id
       AND user_id = p_contributor_user_id  AND is_active) THEN RAISE EXCEPTION
        'Kuruluş sermayesini yalnızca kurumun tek aktif ortağı (kurucu) girebilir! institution_id: %', p_institution_id; END IF;
    IF EXISTS (SELECT 1 FROM institution_partner_application_details WHERE institution_id = p_institution_id)
       OR EXISTS (SELECT 1 FROM institution_partner_exit_details WHERE institution_id = p_institution_id)
       OR EXISTS (SELECT 1 FROM institution_capital_contributions WHERE institution_id = p_institution_id
       AND approval_id IS NOT NULL) THEN RAISE EXCEPTION
       'Ortaklık işlemleri başlamış kurumda kuruluş sermayesi girilemez, ortaklık başvurusu kullanılmalıdır! institution_id: %',
       p_institution_id; END IF; IF p_contribution_type = c_contrib_cash THEN
        v_decimals := fn_assert_valid_currency(v_inst.currency); IF p_cash_amount IS NULL OR p_cash_amount <= 0
        OR p_cash_amount <> ROUND(p_cash_amount, v_decimals) THEN RAISE EXCEPTION
            'Nakit katkı tutarı geçersiz (sıfırdan büyük ve % ondalık haneyi aşmamalı)!', v_decimals; END IF;
        SELECT id INTO v_user_wallet FROM wallets WHERE user_id = p_contributor_user_id AND wallet_type = c_wallet_user
          AND currency = v_inst.currency AND wallet_status <> 2; IF NOT FOUND THEN RAISE EXCEPTION
            'Kurucunun % para biriminde cüzdanı yok!', v_inst.currency; END IF; SELECT id INTO v_inst_wallet FROM wallets
        WHERE institution_id = p_institution_id AND currency = v_inst.currency AND wallet_status <> 2; IF NOT FOUND THEN
            RAISE EXCEPTION 'Kurumun % para biriminde cüzdanı yok!', v_inst.currency; END IF;
        PERFORM fn_wallet_post_transfer(v_user_wallet, v_inst_wallet, p_contributor_user_id, p_cash_amount, v_inst.currency,
        c_tx_capital, jsonb_build_object('founding_capital_institution_id', p_institution_id)); v_value := p_cash_amount;
        INSERT INTO institution_capital_contributions ( institution_id, contributor_user_id, contribution_type,
        cash_amount, cash_currency, contribution_value, valuation_currency, institution_capital_contribution_status,
        resolution_notes) VALUES (p_institution_id, p_contributor_user_id, c_contrib_cash, p_cash_amount, v_inst.currency,
        v_value, v_inst.currency, c_contrib_active, 'Kuruluş sermayesi'); ELSIF p_contribution_type = c_contrib_asset THEN
        IF p_fixed_asset_id IS NULL OR p_valuation_id IS NULL THEN RAISE EXCEPTION
        'Maddi varlık katkısı için fixed_asset_id ve valuation_id zorunludur!'; END IF;
        SELECT valuation_amount, currency, fixed_asset_id INTO v_val_amt, v_val_cur, v_val_asset
        FROM fixed_asset_valuations WHERE id = p_valuation_id; IF NOT FOUND OR v_val_asset <> p_fixed_asset_id THEN
            RAISE EXCEPTION 'Değerleme bu varlığa ait değil!'; END IF; IF v_val_cur <> v_inst.currency THEN RAISE EXCEPTION
            'Değerleme para birimi kurumun ana para biriminden farklı olamaz (çevrim kuralı yok)!'; END IF; v_value := v_val_amt;
        UPDATE fixed_assets SET owner_institution_id = p_institution_id, owner_user_id = NULL, updated_at = CURRENT_TIMESTAMP
        WHERE id = p_fixed_asset_id AND owner_user_id = p_contributor_user_id AND is_active; IF NOT FOUND THEN
            RAISE EXCEPTION 'Varlık katkı sahibinin aktif kişisel malı değil: %', p_fixed_asset_id; END IF;
        INSERT INTO institution_capital_contributions ( institution_id, contributor_user_id, contribution_type,
        fixed_asset_id, valuation_id, contribution_value, valuation_currency, institution_capital_contribution_status,
        resolution_notes) VALUES (p_institution_id, p_contributor_user_id, c_contrib_asset, p_fixed_asset_id, p_valuation_id,
        v_value, v_inst.currency, c_contrib_active, 'Kuruluş sermayesi'); ELSE
        RAISE EXCEPTION 'Geçersiz katkı türü: % (0 nakit, 1 maddi varlık)', p_contribution_type; END IF; END; $$;

COMMIT;