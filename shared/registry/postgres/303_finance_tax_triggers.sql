-- ============================================================================
-- 303_finance_tax_triggers.sql
-- Finans, vergi, muhasebe, cüzdan, kupon ve maddi varlık iş kuralı
-- trigger'ları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Kurum ortaklık hissesi toplamı %100'ü geçemez
DROP TRIGGER IF EXISTS trg_check_institution_equity_total ON institution_shareholders;
CREATE TRIGGER trg_check_institution_equity_total
BEFORE INSERT OR UPDATE OF share_percentage, is_active, institution_id ON institution_shareholders
FOR EACH ROW EXECUTE FUNCTION fn_check_institution_equity_total();

-- Yevmiye fiş borç-alacak denkliği (constraint trigger, deferred)
DROP TRIGGER IF EXISTS trg_check_journal_entry_balance ON journal_entry_lines;
CREATE CONSTRAINT TRIGGER trg_check_journal_entry_balance
AFTER INSERT OR UPDATE OF journal_entry_id, debit_amount, credit_amount, currency OR DELETE
ON journal_entry_lines DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION fn_check_journal_entry_balance();

-- Vergi tahakkuk bakiye senkronu
DROP TRIGGER IF EXISTS trg_sync_tax_accrual_balance ON tax_accruals;
CREATE TRIGGER trg_sync_tax_accrual_balance AFTER INSERT ON tax_accruals
FOR EACH ROW EXECUTE FUNCTION fn_sync_tax_accrual_balance();

-- Vergi tahakkuk değişmezliği
DROP TRIGGER IF EXISTS trg_guard_tax_accrual_change ON tax_accruals;
CREATE TRIGGER trg_guard_tax_accrual_change BEFORE UPDATE OR DELETE ON tax_accruals
FOR EACH ROW EXECUTE FUNCTION fn_guard_tax_accrual_change();

-- İşlem para birimi doğrulama
DROP TRIGGER IF EXISTS trg_validate_transaction_currency ON transactions;
CREATE TRIGGER trg_validate_transaction_currency BEFORE INSERT ON transactions
FOR EACH ROW EXECUTE FUNCTION fn_trg_validate_currency();

-- Cüzdan para birimi doğrulama
DROP TRIGGER IF EXISTS trg_validate_wallet_currency ON wallets;
CREATE TRIGGER trg_validate_wallet_currency BEFORE INSERT ON wallets
FOR EACH ROW EXECUTE FUNCTION fn_trg_validate_currency();

-- Maddi varlık değerleme doğrulama
DROP TRIGGER IF EXISTS trg_validate_fixed_asset_valuation ON fixed_asset_valuations;
CREATE TRIGGER trg_validate_fixed_asset_valuation BEFORE INSERT ON fixed_asset_valuations
FOR EACH ROW EXECUTE FUNCTION fn_validate_fixed_asset_valuation();

-- Maddi varlık defter değeri senkronu
DROP TRIGGER IF EXISTS trg_sync_fixed_asset_book_value ON fixed_asset_valuations;
CREATE TRIGGER trg_sync_fixed_asset_book_value AFTER INSERT ON fixed_asset_valuations
FOR EACH ROW EXECUTE FUNCTION fn_sync_fixed_asset_book_value();

-- Maddi varlık değerleme değişmezliği
DROP TRIGGER IF EXISTS trg_guard_fixed_asset_valuation ON fixed_asset_valuations;
CREATE TRIGGER trg_guard_fixed_asset_valuation BEFORE UPDATE OR DELETE ON fixed_asset_valuations
FOR EACH ROW EXECUTE FUNCTION fn_guard_fixed_asset_valuation();

-- Elden çıkarılmış varlık değişmezliği
DROP TRIGGER IF EXISTS trg_guard_disposed_fixed_asset ON fixed_assets;
CREATE TRIGGER trg_guard_disposed_fixed_asset BEFORE UPDATE ON fixed_assets
FOR EACH ROW WHEN (NOT OLD.is_active) EXECUTE FUNCTION fn_guard_disposed_fixed_asset();

-- Kupon partisi güvenliği
DROP TRIGGER IF EXISTS trg_guard_voucher_batch_change ON voucher_batches;
CREATE TRIGGER trg_guard_voucher_batch_change BEFORE INSERT OR UPDATE OR DELETE ON voucher_batches
FOR EACH ROW EXECUTE FUNCTION fn_guard_voucher_batch_change();

-- Kupon güvenliği
DROP TRIGGER IF EXISTS trg_guard_voucher_change ON vouchers;
CREATE TRIGGER trg_guard_voucher_change BEFORE INSERT OR UPDATE OR DELETE ON vouchers
FOR EACH ROW EXECUTE FUNCTION fn_guard_voucher_change();

-- Kupon partisi audit
DROP TRIGGER IF EXISTS trg_audit_voucher_batch ON voucher_batches;
CREATE TRIGGER trg_audit_voucher_batch AFTER INSERT OR UPDATE ON voucher_batches
FOR EACH ROW EXECUTE FUNCTION fn_audit_voucher_batch();

-- Kupon kullanım audit
DROP TRIGGER IF EXISTS trg_audit_voucher_redeem ON vouchers;
CREATE TRIGGER trg_audit_voucher_redeem AFTER UPDATE ON vouchers FOR EACH ROW
WHEN (OLD.is_used = false AND NEW.is_used = true) EXECUTE FUNCTION fn_audit_voucher_redeem();

DROP TRIGGER IF EXISTS trg_validate_wallet_owner ON wallets;
CREATE TRIGGER trg_validate_wallet_owner BEFORE INSERT OR UPDATE OF wallet_type, user_id ON wallets
FOR EACH ROW EXECUTE FUNCTION fn_trg_validate_wallet_owner();

COMMIT;