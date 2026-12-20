-- ============================================================================
-- 103_journal_functions.sql
-- Yevmiye fiş borç-alacak denkliği kontrolü.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Fiş borç-alacak denkliği: her fiş, para birimi bazında dengeli olmalıdır
CREATE OR REPLACE FUNCTION fn_check_journal_entry_balance() RETURNS TRIGGER AS $$ DECLARE
    v_entry_ids UUID[]; v_entry_id UUID; r_bal RECORD; BEGIN
    IF TG_OP = 'INSERT' THEN v_entry_ids := ARRAY[NEW.journal_entry_id]; ELSIF TG_OP = 'DELETE' THEN
     v_entry_ids := ARRAY[OLD.journal_entry_id]; ELSE v_entry_ids := ARRAY[NEW.journal_entry_id];
        IF OLD.journal_entry_id IS DISTINCT FROM NEW.journal_entry_id THEN v_entry_ids := v_entry_ids || OLD.journal_entry_id;
        END IF; END IF; FOREACH v_entry_id IN ARRAY v_entry_ids LOOP FOR r_bal IN SELECT currency,
                   COALESCE(SUM(debit_amount), 0)  AS total_debit, COALESCE(SUM(credit_amount), 0) AS total_credit
            FROM journal_entry_lines WHERE journal_entry_id = v_entry_id GROUP BY currency
            HAVING COALESCE(SUM(debit_amount), 0) <> COALESCE(SUM(credit_amount), 0) LOOP
            RAISE EXCEPTION 'Muhasebe fişi borç/alacak dengesizliği! journal_entry_id: %, para birimi: %, toplam borç: %, toplam alacak: %',
                v_entry_id, r_bal.currency, r_bal.total_debit, r_bal.total_credit; END LOOP; END LOOP;
    RETURN NULL; END; $$ LANGUAGE plpgsql;

COMMIT;