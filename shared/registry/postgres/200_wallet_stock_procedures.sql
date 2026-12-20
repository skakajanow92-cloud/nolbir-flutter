-- ============================================================================
-- 200_wallet_stock_procedures.sql
-- Cüzdan bakiye ayarlama, sepet stok rezervasyonu, satış kesinleştirme.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Cüzdan bakiyesini artırır (+) veya azaltır (-). Negatif bakiyeye izin verilmez.
CREATE OR REPLACE PROCEDURE sp_adjust_wallet_balance( p_wallet_type SMALLINT, p_owner_id INTEGER,
    p_currency SMALLINT, p_amount      DECIMAL(18,8) ) LANGUAGE plpgsql AS $$ DECLARE
    v_wallet_id UUID; v_balance   DECIMAL(18,8); v_status    SMALLINT; BEGIN
    IF p_wallet_type NOT IN (0, 1, 2) THEN RAISE EXCEPTION 'Geçersiz cüzdan türü: %', p_wallet_type; END IF;
    IF p_amount IS NULL OR p_amount = 0 THEN RAISE EXCEPTION 'Tutar 0 olamaz.'; END IF;
    SELECT id, balance, wallet_status INTO v_wallet_id, v_balance, v_status FROM wallets
    WHERE currency = p_currency AND wallet_status <> 2 AND CASE WHEN p_wallet_type = 1 THEN institution_id = p_owner_id
        ELSE user_id = p_owner_id AND wallet_type = p_wallet_type END FOR UPDATE; IF NOT FOUND THEN
        RAISE EXCEPTION 'Cüzdan bulunamadı (tür: %, sahip: %, para birimi: %).',
            p_wallet_type, p_owner_id, p_currency; END IF; IF v_status <> 0 THEN
        RAISE EXCEPTION 'Cüzdan aktif değil (id: %, durum: %).', v_wallet_id, v_status; END IF;
    IF v_balance + p_amount < 0 THEN RAISE EXCEPTION 'Yetersiz bakiye (cüzdan: %, bakiye: %, işlem: %).',
        v_wallet_id, v_balance, p_amount; END IF; UPDATE wallets
    SET balance = balance + p_amount, updated_at = CURRENT_TIMESTAMP WHERE id = v_wallet_id; END; $$;

-- SEPET / REZERVASYON TUTMA
CREATE OR REPLACE PROCEDURE sp_reserve_cart_stock( p_listing_id UUID, p_branch_id  UUID, p_quantity   INTEGER,
    p_lot_no VARCHAR DEFAULT NULL ) LANGUAGE plpgsql AS $$ DECLARE v_institution_id INTEGER; v_is_service BOOLEAN;
    v_rows INT; BEGIN IF p_quantity IS NULL OR p_quantity <= 0 THEN
        RAISE EXCEPTION 'Rezervasyon miktarı sıfırdan büyük olmalıdır!'; END IF;
    SELECT institution_id, is_service INTO v_institution_id, v_is_service
    FROM listings WHERE id = p_listing_id; IF NOT FOUND THEN RAISE EXCEPTION 'İlan bulunamadı: %', p_listing_id;
    END IF; IF v_institution_id IS NULL OR v_is_service THEN
        RAISE EXCEPTION 'Bu ilan şube stoğu tutmuyor (bireysel satıcı veya hizmet): %', p_listing_id; END IF;
    UPDATE listing_branch_stock
    SET reserved_quantity = reserved_quantity + p_quantity, updated_at = CURRENT_TIMESTAMP
    WHERE listing_id = p_listing_id AND branch_id = p_branch_id
      AND COALESCE(lot_no, '') = COALESCE(p_lot_no, '')
      AND (stock_quantity - reserved_quantity) >= p_quantity;
    GET DIAGNOSTICS v_rows = ROW_COUNT; IF v_rows = 0 THEN
        RAISE EXCEPTION 'Yetersiz stok! listing_id: %, branch_id: %, lot: %, talep: %',
        p_listing_id, p_branch_id, COALESCE(p_lot_no, '-'), p_quantity; END IF; END; $$;

CREATE OR REPLACE PROCEDURE sp_release_cart_stock( p_listing_id UUID, p_branch_id  UUID, p_quantity INTEGER,
    p_lot_no VARCHAR DEFAULT NULL ) LANGUAGE plpgsql AS $$ BEGIN UPDATE listing_branch_stock
    SET reserved_quantity = GREATEST(reserved_quantity - p_quantity, 0), updated_at = CURRENT_TIMESTAMP
    WHERE listing_id = p_listing_id AND branch_id = p_branch_id AND COALESCE(lot_no, '') = COALESCE(p_lot_no, ''); END; $$;

-- SATIŞI KESİNLEŞTİRME (online checkout VEYA POS satışı)
CREATE OR REPLACE PROCEDURE sp_finalize_stock_sale( p_listing_id UUID, p_branch_id UUID, p_quantity INTEGER,
    p_sales_channel SMALLINT, p_reference_id UUID, p_performed_by_user_id INTEGER DEFAULT NULL,
    p_lot_no VARCHAR DEFAULT NULL ) LANGUAGE plpgsql AS $$ DECLARE
    c_mv_online_sale        CONSTANT SMALLINT := 1;
    c_mv_pos_sale           CONSTANT SMALLINT := 2;
    c_ref_marketplace_order CONSTANT SMALLINT := 4;
    v_movement_type  SMALLINT; v_institution_id INTEGER; v_is_service     BOOLEAN; v_order_channel  SMALLINT;
    BEGIN IF p_quantity IS NULL OR p_quantity <= 0 THEN RAISE EXCEPTION 'Satış miktarı sıfırdan büyük olmalıdır!'; END IF;
    v_movement_type := CASE p_sales_channel WHEN 0 THEN c_mv_online_sale WHEN 1 THEN c_mv_pos_sale END;
    IF v_movement_type IS NULL THEN RAISE EXCEPTION 'Geçersiz satış kanalı: %', p_sales_channel; END IF;
    SELECT institution_id, is_service INTO v_institution_id, v_is_service
    FROM listings WHERE id = p_listing_id; IF NOT FOUND THEN
        RAISE EXCEPTION 'İlan bulunamadı: %', p_listing_id; END IF; IF v_institution_id IS NULL OR v_is_service THEN
        RAISE EXCEPTION 'Bu ilan şube stoğu tutmuyor (bireysel satıcı veya hizmet): %', p_listing_id; END IF;
    SELECT sales_channel INTO v_order_channel FROM marketplace_orders WHERE id = p_reference_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Sipariş bulunamadı: %', p_reference_id;
    END IF; IF v_order_channel <> p_sales_channel THEN
        RAISE EXCEPTION 'Satış kanalı siparişle uyuşmuyor (sipariş: %, istenen: %)', v_order_channel, p_sales_channel;
    END IF; IF NOT EXISTS ( SELECT 1 FROM order_items WHERE order_id = p_reference_id AND listing_id = p_listing_id
        AND branch_id = p_branch_id AND COALESCE(lot_no, '') = COALESCE(p_lot_no, '') AND seller_institution_id = v_institution_id
        AND quantity >= p_quantity ) THEN
        RAISE EXCEPTION 'Siparişte bu ilan/şube/parti için yeterli miktarda kalem yok! order_id: %', p_reference_id; END IF;
    IF EXISTS ( SELECT 1 FROM stock_movements WHERE reference_type = c_ref_marketplace_order AND reference_id = p_reference_id
        AND listing_id = p_listing_id AND branch_id = p_branch_id AND COALESCE(lot_no, '') = COALESCE(p_lot_no, '')
          AND movement_type IN (c_mv_online_sale, c_mv_pos_sale) ) THEN
        RAISE EXCEPTION 'Bu sipariş kalemi için stok zaten düşülmüş! order_id: %', p_reference_id; END IF;
    IF p_sales_channel = 0 THEN CALL sp_release_cart_stock(p_listing_id, p_branch_id, p_quantity, p_lot_no); END IF;
    INSERT INTO stock_movements ( institution_id, listing_id, branch_id, lot_no, movement_type, quantity_delta,
        reference_type, reference_id, performed_by_user_id) VALUES (
        v_institution_id, p_listing_id, p_branch_id, p_lot_no, v_movement_type, -p_quantity,
        c_ref_marketplace_order, p_reference_id, p_performed_by_user_id); END; $$;

COMMIT;