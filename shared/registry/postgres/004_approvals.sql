-- ============================================================================
-- 004_approvals.sql
-- Onay motoru: approvals, eligible voters, votes.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Sistemin tum onaylama islemleri bilgilerini tutar
CREATE TABLE IF NOT EXISTS approvals (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    requester_root_id INTEGER NOT NULL REFERENCES users(id),
    requester_role SMALLINT NOT NULL,
    approval_type SMALLINT NOT NULL,
    approval_status SMALLINT DEFAULT 0,
    priority_score INTEGER DEFAULT 0,
    total_weight NUMERIC(10,4) NOT NULL DEFAULT 0,
    approve_weight NUMERIC(10,4) NOT NULL DEFAULT 0,
    reject_weight NUMERIC(10,4) NOT NULL DEFAULT 0,
    approval_threshold  NUMERIC(5,4)  NOT NULL DEFAULT 0.5000,
    request_data JSONB NOT NULL,
    decided_at TIMESTAMP WITH TIME ZONE,
    ai_analysis_report JSONB,
    reviewer_notes TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    expires_at TIMESTAMP WITH TIME ZONE );
CREATE INDEX IF NOT EXISTS idx_approvals_request_data_gin ON approvals USING gin (request_data);
CREATE INDEX IF NOT EXISTS idx_approvals_ai_analysis_report_gin ON approvals USING gin (ai_analysis_report);

-- Onaylama mekanizmasinda oy agirligini dondurma
CREATE TABLE IF NOT EXISTS approval_eligible_voters (
    approval_id UUID NOT NULL REFERENCES approvals(id) ON DELETE RESTRICT,
    voter_id INTEGER NOT NULL REFERENCES users(id),
    voter_type SMALLINT NOT NULL,
    vote_weight NUMERIC(10,4) NOT NULL CHECK (vote_weight > 0),
    PRIMARY KEY (approval_id, voter_id) );

-- Onaylama icin verilen oy bilgilerini tutar
CREATE TABLE IF NOT EXISTS approval_votes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    approval_id UUID NOT NULL REFERENCES approvals(id) ON DELETE RESTRICT,
    voter_id INTEGER NOT NULL REFERENCES users(id),
    voter_type SMALLINT NOT NULL,
    vote BOOLEAN NOT NULL,
    comment TEXT,
    vote_weight NUMERIC(10, 4) NOT NULL DEFAULT 1.0000,
    voted_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT unq_voter_per_approval UNIQUE (approval_id, voter_id),
    CONSTRAINT fk_vote_eligible FOREIGN KEY (approval_id, voter_id)
        REFERENCES approval_eligible_voters(approval_id, voter_id) );
CREATE INDEX IF NOT EXISTS idx_approval_votes_lookup ON approval_votes(approval_id, voter_id);

COMMIT;