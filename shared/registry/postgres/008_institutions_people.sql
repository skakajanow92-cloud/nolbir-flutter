-- ============================================================================
-- 008_institutions_people.sql
-- Kurum ortakları, çalışan pozisyonları, ortak/çalışan başvuruları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Rol preset'leri — pozisyon oluşturulurken uygulanacak izin setleri.
-- Kaynak: 13_role_presets.json (registry). DB'ye taşındı ki fn_apply_default_position_permissions
-- buradan okuyabilsin (kural: PG tek doğruluk kaynağı).
CREATE TABLE IF NOT EXISTS role_presets (
    id SERIAL PRIMARY KEY,
    preset_key VARCHAR(50) UNIQUE NOT NULL,
    name VARCHAR(100) NOT NULL,
    audience SMALLINT NOT NULL,              -- 0=INSTITUTION, 1=PLATFORM
    default_position_type SMALLINT,           -- 0=SALARIED_EMPLOYEE, 1=COMMISSION_WORKER, 2=EQUITY_PARTNER, 3=MANAGING_PARTNER
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP);

-- Preset'in izinleri — worker_permission_catalog.permission_key'e referans
CREATE TABLE IF NOT EXISTS role_preset_permissions (
    id SERIAL PRIMARY KEY,
    preset_id INTEGER NOT NULL REFERENCES role_presets(id) ON DELETE CASCADE,
    permission_key SMALLINT NOT NULL,         -- worker_permission_key enum değeri
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_preset_permission UNIQUE (preset_id, permission_key) );

-- Kurum ortaklari
CREATE TABLE IF NOT EXISTS institution_shareholders (
    id SERIAL PRIMARY KEY,
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    share_percentage NUMERIC(9, 8) NOT NULL CHECK (share_percentage >= 0 AND share_percentage <= 1),
    partner_type SMALLINT NOT NULL DEFAULT 0,
    board_member BOOLEAN NOT NULL DEFAULT false,
    is_active BOOLEAN NOT NULL DEFAULT true,
    exited_at TIMESTAMP WITH TIME ZONE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_is_id_institution_user UNIQUE (id,institution_id,user_id),
    CONSTRAINT chk_shareholder_active_share CHECK ((is_active AND share_percentage > 0 AND exited_at IS NULL) OR
        (NOT is_active AND share_percentage = 0 AND exited_at IS NOT NULL)) );
CREATE UNIQUE INDEX IF NOT EXISTS uq_institution_shareholder_active
    ON institution_shareholders(institution_id, user_id) WHERE is_active;
CREATE INDEX IF NOT EXISTS idx_inst_shareholders ON institution_shareholders(institution_id);

-- Calisanlarin sirketlerdeki pozisyonlari
CREATE TABLE IF NOT EXISTS worker_institution_positions (
    id SERIAL PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    branch_id UUID,
    position_type SMALLINT NOT NULL DEFAULT 0,
    department_id UUID REFERENCES institution_departments(id) ON DELETE RESTRICT,
    job_title VARCHAR(100),
    preset_key VARCHAR(50) REFERENCES role_presets(preset_key) ON DELETE RESTRICT,
    work_mode SMALLINT NOT NULL DEFAULT 0,
    monthly_salary DECIMAL(18, 8) DEFAULT 0.00 CHECK (monthly_salary >= 0),
    commission_rate DECIMAL(5, 4) DEFAULT 0.0000 CHECK (commission_rate >= 0 AND commission_rate <= 1.0000),
    currency SMALLINT NOT NULL DEFAULT 0,
    contract_media_id UUID REFERENCES media_assets(id) ON DELETE RESTRICT,
    is_active BOOLEAN NOT NULL DEFAULT true,
    started_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP,
    notice_given_at TIMESTAMP WITH TIME ZONE,
    ended_at TIMESTAMP WITH TIME ZONE,
    termination_type SMALLINT,
    terminated_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    termination_reason TEXT,
    termination_internal_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    termination_external_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_wip_work_mode_valid CHECK (work_mode BETWEEN 0 AND 2),
    CONSTRAINT chk_wip_remote_no_branch CHECK (work_mode <> 1 OR branch_id IS NULL),
    CONSTRAINT uq_wip_id_institution UNIQUE (id, institution_id),
    CONSTRAINT fk_wip_branch FOREIGN KEY (branch_id, institution_id)
        REFERENCES institution_branches (id, institution_id) ON DELETE RESTRICT,
    CONSTRAINT chk_wip_termination CHECK ((is_active AND ended_at IS NULL AND termination_type IS NULL) OR
        (NOT is_active AND ended_at IS NOT NULL AND termination_type IS NOT NULL)) );
CREATE INDEX IF NOT EXISTS idx_wip_institution ON worker_institution_positions(institution_id, is_active);
CREATE UNIQUE INDEX IF NOT EXISTS uq_wip_user_institution ON worker_institution_positions
    (user_id, institution_id) WHERE is_active = true;
CREATE INDEX IF NOT EXISTS idx_wip_department ON worker_institution_positions(department_id) WHERE department_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_wip_work_mode ON worker_institution_positions(institution_id, work_mode, is_active);
CREATE INDEX IF NOT EXISTS idx_wip_job_title
    ON worker_institution_positions(institution_id, job_title) WHERE job_title IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_wip_preset_key ON worker_institution_positions(preset_key) WHERE preset_key IS NOT NULL;
COMMENT ON COLUMN worker_institution_positions.termination_internal_approval_id IS
    'İç onay: kurul oyu / istifa (approval_type=20)';
COMMENT ON COLUMN worker_institution_positions.termination_external_approval_id IS
    'Dış onay: platform moderatörlerinin onayı (approval_type=21)';
COMMENT ON COLUMN worker_institution_positions.department_id IS
    'Çalışanın departmanı. branch_id NULL ise departman kurum geneli olmalı veya NULL kalabilir.';
COMMENT ON COLUMN worker_institution_positions.job_title IS
    'Pozisyon unvanı (örn. "Satış Müdürü", "Kasiyer", "Üretim Operatörü").';
COMMENT ON COLUMN worker_institution_positions.work_mode IS
    'Çalışma şekli: 0=ONSITE, 1=REMOTE (branch_id NULL olmalı), 2=HYBRID';

-- Sirketlere ortak alimi ile ilgili bilgileri tutar
CREATE TABLE IF NOT EXISTS institution_partner_application_details (
    approval_id UUID PRIMARY KEY REFERENCES approvals(id) ON DELETE RESTRICT,
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    offered_total_value DECIMAL(18,8) NOT NULL CHECK (offered_total_value > 0),
    projected_equity_percentage NUMERIC(9,8) GENERATED ALWAYS AS
        ((offered_total_value / (company_value_snapshot + offered_total_value))::NUMERIC(9,8)) STORED,
    currency SMALLINT NOT NULL DEFAULT 0,
    company_value_snapshot DECIMAL(18,8) NOT NULL CHECK (company_value_snapshot >= 0),
    motivation_text TEXT,
    resulting_shareholder_id INTEGER REFERENCES institution_shareholders(id) ON DELETE RESTRICT,
    is_open BOOLEAN NOT NULL DEFAULT TRUE,
    application_kind SMALLINT NOT NULL DEFAULT 0,
    position_type SMALLINT,
    CONSTRAINT chk_partner_app_kind CHECK ((application_kind = 0 AND position_type IN (2, 3)) OR
        (application_kind = 1 AND position_type IS NULL)));
CREATE INDEX IF NOT EXISTS idx_partner_app_details_institution
    ON institution_partner_application_details (institution_id);

-- Sirketlere eleman alimi ile ilgili bilgileri tutar
CREATE TABLE IF NOT EXISTS institution_employment_applications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    applicant_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    position_type SMALLINT NOT NULL DEFAULT 0,
    proposed_monthly_salary DECIMAL(18, 8) DEFAULT 0.00 CHECK (proposed_monthly_salary >= 0),
    proposed_commission_rate DECIMAL(5, 4) DEFAULT 0.0000 CHECK (proposed_commission_rate >= 0 AND proposed_commission_rate <= 1.0000),
    currency SMALLINT DEFAULT 0,
    cover_note TEXT,
    institution_employment_application_status SMALLINT NOT NULL DEFAULT 0,
    reviewed_by_user_id INTEGER REFERENCES users(id) ON DELETE RESTRICT,
    review_note TEXT,
    resulting_position_id INTEGER REFERENCES worker_institution_positions(id) ON DELETE RESTRICT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    decided_at TIMESTAMP WITH TIME ZONE,
    CONSTRAINT chk_employment_no_self_review
       CHECK (reviewed_by_user_id IS NULL OR reviewed_by_user_id <> applicant_user_id),
    CONSTRAINT chk_employment_position_type CHECK (position_type IN (0, 1)) );
CREATE INDEX IF NOT EXISTS idx_employment_apps_institution ON institution_employment_applications(institution_id, institution_employment_application_status);
CREATE INDEX IF NOT EXISTS idx_employment_apps_applicant ON institution_employment_applications(applicant_user_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_employment_apps_pending ON institution_employment_applications (institution_id, applicant_user_id)
    WHERE institution_employment_application_status = 0;

-- Ortakliktan cikis detayi (approvals ile 1:1)
CREATE TABLE IF NOT EXISTS institution_partner_exit_details (
    approval_id UUID PRIMARY KEY REFERENCES approvals(id) ON DELETE RESTRICT,
    institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    shareholder_id INTEGER NOT NULL REFERENCES institution_shareholders(id) ON DELETE RESTRICT,
    exit_type SMALLINT NOT NULL DEFAULT 0,
    redistribution_mode SMALLINT NOT NULL,
    reason TEXT NOT NULL,
    is_open BOOLEAN NOT NULL DEFAULT TRUE,
    internal_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    external_approval_id UUID REFERENCES approvals(id) ON DELETE RESTRICT,
    CONSTRAINT chk_pea_exit_type CHECK (exit_type IN (0, 1)),
    CONSTRAINT chk_pea_redistribution_mode CHECK (redistribution_mode IN (0, 1)));
CREATE UNIQUE INDEX IF NOT EXISTS uq_partner_exit_open
    ON institution_partner_exit_details (shareholder_id) WHERE is_open;
COMMENT ON COLUMN institution_partner_exit_details.internal_approval_id IS
    'İç onay: kurul oyu / gönüllü çıkışta kendi oyu (approval_type=5)';
COMMENT ON COLUMN institution_partner_exit_details.external_approval_id IS
    'Dış onay: platform moderatörlerinin onayı (approval_type=16)';



COMMIT;