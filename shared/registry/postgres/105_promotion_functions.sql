-- ============================================================================
-- 105_promotion_functions.sql
-- Promosyon limit doğrulaması, kullanım sayacı, çıkar çatışması kontrolü.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

CREATE OR REPLACE FUNCTION fn_validate_promotion_limits() RETURNS TRIGGER AS $$ DECLARE
    v_promo promotions%ROWTYPE; v_user_uses INTEGER; BEGIN
    SELECT * INTO v_promo FROM promotions WHERE id = NEW.promotion_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Kampanya bulunamadı: %', NEW.promotion_id; END IF;
    IF NOT v_promo.is_active OR CURRENT_TIMESTAMP NOT BETWEEN v_promo.promotion_starts_at AND v_promo.promotion_expires_at THEN
        RAISE EXCEPTION 'Kampanya aktif değil veya süresi dışında!'; END IF;
    IF v_promo.max_total_uses IS NOT NULL AND v_promo.current_uses >= v_promo.max_total_uses THEN
        RAISE EXCEPTION 'Kampanya toplam kullanım limitine ulaştı!'; END IF;
    SELECT COUNT(*) INTO v_user_uses FROM promotion_redemptions
    WHERE promotion_id = NEW.promotion_id AND user_id = NEW.user_id;
    IF v_user_uses >= v_promo.max_uses_per_user THEN RAISE EXCEPTION 'Kullanıcı bu kampanyayı kullanma limitine ulaştı!'; END IF;
    IF v_promo.campaign_scope = 0 THEN IF v_promo.issuer_institution_id IS DISTINCT FROM NEW.redeemed_institution_id THEN
            RAISE EXCEPTION 'Kampanya sadece ihraç eden kurumda geçerli!'; END IF;
    ELSIF v_promo.campaign_scope = 1 THEN IF NEW.redeemed_institution_id IS DISTINCT FROM v_promo.issuer_institution_id
           AND NOT (NEW.redeemed_institution_id = ANY (COALESCE(v_promo.target_institution_ids, '{}'))) THEN
            RAISE EXCEPTION 'Kampanya bu kurumda geçerli değil (institution_id: %)', NEW.redeemed_institution_id; END IF; END IF;
    IF v_promo.discount_type <> 0 THEN IF v_promo.currency IS DISTINCT FROM NEW.currency THEN
        RAISE EXCEPTION 'İndirim para birimi kampanya para biriminden farklı (kampanya: %, kayıt: %)',
        v_promo.currency, NEW.currency; END IF; IF NEW.applied_discount_amount > v_promo.discount_value THEN
        RAISE EXCEPTION 'Uygulanan indirim kampanya tutarını aşıyor (% > %)', NEW.applied_discount_amount, v_promo.discount_value;
        END IF; END IF;
    IF v_promo.max_discount_amount IS NOT NULL AND NEW.applied_discount_amount > v_promo.max_discount_amount THEN
        RAISE EXCEPTION 'Uygulanan indirim tavan tutarı aşıyor (% > %)',
            NEW.applied_discount_amount, v_promo.max_discount_amount; END IF;
        RETURN NEW; END; $$ LANGUAGE plpgsql;

-- Kullanım sayacı: kayıt eklenince artar, silinirse azalır
CREATE OR REPLACE FUNCTION fn_track_promotion_usage() RETURNS TRIGGER AS $$ BEGIN
    IF TG_OP = 'INSERT' THEN UPDATE promotions SET current_uses = current_uses + 1, updated_at = CURRENT_TIMESTAMP
        WHERE id = NEW.promotion_id; ELSE UPDATE promotions
        SET current_uses = GREATEST(current_uses - 1, 0), updated_at = CURRENT_TIMESTAMP
        WHERE id = OLD.promotion_id; END IF; RETURN NULL;  END; $$ LANGUAGE plpgsql;

-- 4) PROMOSYON OLUŞTURMADA ÇIKAR ÇATIŞMASI BARİYERİ
CREATE OR REPLACE FUNCTION fn_check_promotion_conflict() RETURNS TRIGGER AS $$ DECLARE
    v_conflicting INTEGER; v_missing INTEGER; BEGIN
    IF COALESCE(cardinality(NEW.target_institution_ids), 0) > 0 THEN SELECT t INTO v_missing
        FROM unnest(NEW.target_institution_ids) AS t WHERE NOT EXISTS (SELECT 1 FROM institutions WHERE id = t)
        LIMIT 1; IF v_missing IS NOT NULL THEN RAISE EXCEPTION 'Hedef kurum bulunamadı: %', v_missing; END IF; END IF;
    IF NEW.created_by_user_id IS NULL OR COALESCE(cardinality(NEW.target_institution_ids), 0) = 0 THEN RETURN NEW; END IF;
    SELECT t INTO v_conflicting FROM unnest(NEW.target_institution_ids) AS t
    WHERE t IS DISTINCT FROM NEW.issuer_institution_id AND fn_is_user_affiliated_with_institution(NEW.created_by_user_id, t) LIMIT 1;
    IF v_conflicting IS NOT NULL THEN RAISE EXCEPTION
        'Çıkar çatışması: Kampanyayı oluşturan kullanıcı, hedef kurumlardan birine bağlı! user_id: %, institution_id: %',
        NEW.created_by_user_id, v_conflicting; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

COMMIT;