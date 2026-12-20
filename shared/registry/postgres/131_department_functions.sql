-- ============================================================================
-- 131_department_functions.sql
-- Departman-şube tutarlılığı ve departman yöneticisi doğrulaması.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Department branch-department tutarlılık trigger'ı
CREATE OR REPLACE FUNCTION fn_check_position_department_consistency() RETURNS TRIGGER AS $$ DECLARE
    v_dept_branch UUID; v_dept_inst   INTEGER; BEGIN IF NEW.department_id IS NULL THEN RETURN NEW; END IF;
    SELECT branch_id, institution_id INTO v_dept_branch, v_dept_inst FROM institution_departments
        WHERE id = NEW.department_id AND is_active; IF NOT FOUND THEN
        RAISE EXCEPTION 'Departman bulunamadı veya aktif değil: %', NEW.department_id; END IF;
    IF v_dept_inst <> NEW.institution_id THEN RAISE EXCEPTION 'Departman bu kuruma ait değil (dept_inst=% , position_inst=%)',
        v_dept_inst, NEW.institution_id; END IF;
    IF v_dept_branch IS NOT NULL AND NEW.branch_id IS DISTINCT FROM v_dept_branch THEN
        RAISE EXCEPTION 'Departman şubeye özel (branch=%) ancak pozisyon farklı şubede (branch=%)',
        v_dept_branch, NEW.branch_id; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

-- Department manager tutarlılık trigger'ı
CREATE OR REPLACE FUNCTION fn_check_department_manager() RETURNS TRIGGER AS $$ BEGIN IF NEW.manager_user_id IS NULL THEN
    RETURN NEW; END IF; IF NOT EXISTS ( SELECT 1 FROM worker_institution_positions WHERE user_id = NEW.manager_user_id
        AND institution_id = NEW.institution_id AND is_active ) AND NOT EXISTS ( SELECT 1 FROM institution_shareholders
        WHERE user_id = NEW.manager_user_id AND institution_id = NEW.institution_id AND is_active ) THEN RAISE EXCEPTION
        'Departman yöneticisi (user_id=%) bu kurumun (institution_id=%) aktif çalışanı veya ortağı değil',
        NEW.manager_user_id, NEW.institution_id; END IF; RETURN NEW; END; $$ LANGUAGE plpgsql;

COMMIT;