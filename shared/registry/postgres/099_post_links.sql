-- ============================================================================
-- 099_post_links.sql
-- Tüm dosyalar oluşturulduktan sonra eklenen gecikmeli FK'ler.
-- Bu dosya, tablolar arası döngüsel/gecikmeli bağımlılıkları çözer.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- ----------------------------------------------------------------------------
-- 001_system_infrastructure.sql'de bırakılan FK'ler
-- ----------------------------------------------------------------------------
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_system_setup_state_founder') THEN
        ALTER TABLE system_setup_state
            ADD CONSTRAINT fk_system_setup_state_founder
            FOREIGN KEY (founder_user_id) REFERENCES users(id) ON DELETE RESTRICT;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_system_setup_state_platform_institution') THEN
        ALTER TABLE system_setup_state
            ADD CONSTRAINT fk_system_setup_state_platform_institution
            FOREIGN KEY (platform_institution_id) REFERENCES institutions(id) ON DELETE RESTRICT;
    END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 002_reference_data.sql'de bırakılan FK'ler
-- ----------------------------------------------------------------------------
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_licensed_banks_license_media') THEN
        ALTER TABLE licensed_banks
            ADD CONSTRAINT fk_licensed_banks_license_media
            FOREIGN KEY (license_media_id) REFERENCES media_assets(id) ON DELETE RESTRICT;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_exchange_rate_sources_partner_bank') THEN
        ALTER TABLE exchange_rate_sources
            ADD CONSTRAINT fk_exchange_rate_sources_partner_bank
            FOREIGN KEY (partner_bank_id) REFERENCES partner_banks(id) ON DELETE RESTRICT;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_system_feature_flags_updated_by') THEN
        ALTER TABLE system_feature_flags
            ADD CONSTRAINT fk_system_feature_flags_updated_by
            FOREIGN KEY (updated_by_user_id) REFERENCES users(id);
    END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 003_users_and_auth.sql'de bırakılan FK
-- ----------------------------------------------------------------------------
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_gdpr_approval') THEN
        ALTER TABLE gdpr_anonymization_requests
            ADD CONSTRAINT fk_gdpr_approval
            FOREIGN KEY (approval_id) REFERENCES approvals(id) ON DELETE RESTRICT;
    END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 006_users_profile.sql'de bırakılan FK
-- ----------------------------------------------------------------------------
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_ivs_branch') THEN
        ALTER TABLE identity_verification_sessions
            ADD CONSTRAINT fk_ivs_branch
            FOREIGN KEY (branch_id) REFERENCES institution_branches(id) ON DELETE RESTRICT;
    END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 007_institutions_core.sql'de bırakılan FK'ler
-- ----------------------------------------------------------------------------
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_icdl_shareholder') THEN
        ALTER TABLE institution_closure_distribution_log
            ADD CONSTRAINT fk_icdl_shareholder
            FOREIGN KEY (shareholder_id) REFERENCES institution_shareholders(id) ON DELETE RESTRICT;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_icdl_fixed_asset') THEN
        ALTER TABLE institution_closure_distribution_log
            ADD CONSTRAINT fk_icdl_fixed_asset
            FOREIGN KEY (fixed_asset_id) REFERENCES fixed_assets(id) ON DELETE RESTRICT;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_icdl_valuation') THEN
        ALTER TABLE institution_closure_distribution_log
            ADD CONSTRAINT fk_icdl_valuation
            FOREIGN KEY (valuation_id) REFERENCES fixed_asset_valuations(id) ON DELETE RESTRICT;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_icdl_transaction') THEN
        ALTER TABLE institution_closure_distribution_log 
        ADD CONSTRAINT fk_icdl_transaction FOREIGN KEY 
        (transaction_id, transaction_created_at) 
        REFERENCES transactions(id, created_at) ON DELETE RESTRICT;
    END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 009_institutions_finance.sql'de bırakılan FK'ler
-- ----------------------------------------------------------------------------
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_tax_accrual_transaction') THEN
        ALTER TABLE tax_accruals ADD CONSTRAINT fk_tax_accrual_transaction 
        FOREIGN KEY (transaction_id, transaction_created_at)
        REFERENCES transactions(id, created_at) ON DELETE RESTRICT;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_idr_transaction') THEN
        ALTER TABLE institution_deposit_requests ADD CONSTRAINT fk_idr_transaction 
        FOREIGN KEY (transaction_id, transaction_created_at)
        REFERENCES transactions(id, created_at) ON DELETE RESTRICT;
    END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 016_consortiums_b2b.sql'de bırakılan FK (listings)
-- ----------------------------------------------------------------------------
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_dssl_listing') THEN
        ALTER TABLE distributor_stock_sync_log
            ADD CONSTRAINT fk_dssl_listing
            FOREIGN KEY (listing_id, manufacturer_institution_id)
            REFERENCES listings (id, institution_id) ON DELETE RESTRICT;
    END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 021_direct_messages.sql'de bırakılan FK (second_hand_listings)
-- ----------------------------------------------------------------------------
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_dm_threads_listing') THEN
        ALTER TABLE direct_message_threads
            ADD CONSTRAINT fk_dm_threads_listing
            FOREIGN KEY (related_listing_id) REFERENCES second_hand_listings(id) ON DELETE RESTRICT;
    END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 023_listings_details.sql'de bırakılan FK'ler (order_items)
-- ----------------------------------------------------------------------------
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_sed_item') THEN
        ALTER TABLE service_engagement_details
            ADD CONSTRAINT fk_sed_item
            FOREIGN KEY (order_item_id, listing_id)
            REFERENCES order_items (id, listing_id) ON DELETE RESTRICT;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_ee_item') THEN
        ALTER TABLE education_enrollments
            ADD CONSTRAINT fk_ee_item
            FOREIGN KEY (order_item_id, listing_id)
            REFERENCES order_items (id, listing_id) ON DELETE RESTRICT;
    END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 024_orders_escrow.sql'de bırakılan FK'ler
-- ----------------------------------------------------------------------------
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_order_pos') THEN
        ALTER TABLE marketplace_orders
            ADD CONSTRAINT fk_order_pos
            FOREIGN KEY (pos_session_id, seller_institution_id)
            REFERENCES pos_sessions (id, institution_id) ON DELETE RESTRICT;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_cpd_run') THEN
        ALTER TABLE custom_production_details
            ADD CONSTRAINT fk_cpd_run
            FOREIGN KEY (production_run_id, institution_id)
            REFERENCES production_runs (id, institution_id) ON DELETE RESTRICT;
    END IF;
END $$;

-- ----------------------------------------------------------------------------
-- 027_inventory.sql'de bırakılan FK (production_runs)
-- ----------------------------------------------------------------------------
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_sm_production_run') THEN
        ALTER TABLE stock_movements
            ADD CONSTRAINT fk_sm_production_run
            FOREIGN KEY (production_run_id) REFERENCES production_runs(id) ON DELETE RESTRICT;
    END IF;
END $$;

COMMIT;