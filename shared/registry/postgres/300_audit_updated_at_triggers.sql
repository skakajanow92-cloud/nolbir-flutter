-- ============================================================================
-- 300_audit_updated_at_triggers.sql
-- Audit log değişiklik trigger'ı ve updated_at otomatik güncelleme trigger'ları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

CREATE EXTENSION IF NOT EXISTS "uuid-ossp" SCHEMA nolbir_flutter;
CREATE EXTENSION IF NOT EXISTS pgcrypto SCHEMA nolbir_flutter;

-- audit log changes trigger
DROP TRIGGER IF EXISTS trg_audit_users ON users;
CREATE TRIGGER trg_audit_users AFTER UPDATE OR DELETE ON users
FOR EACH ROW EXECUTE FUNCTION fn_audit_log_changes();

-- update updated_at column trigger'ları
DROP TRIGGER IF EXISTS trg_sc_updated_at ON supported_currencies;
CREATE TRIGGER trg_sc_updated_at BEFORE UPDATE ON supported_currencies
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_gta_updated_at ON government_tax_authorities;
CREATE TRIGGER trg_gta_updated_at BEFORE UPDATE ON government_tax_authorities
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_trar_updated_at ON tax_rates_and_rules;
CREATE TRIGGER trg_trar_updated_at BEFORE UPDATE ON tax_rates_and_rules
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_approval_updated_at ON approvals;
CREATE TRIGGER trg_approval_updated_at BEFORE UPDATE ON approvals
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_media_asset_updated_at ON media_assets;
CREATE TRIGGER trg_media_asset_updated_at BEFORE UPDATE ON media_assets
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_institution_updated_at ON institutions;
CREATE TRIGGER trg_institution_updated_at BEFORE UPDATE ON institutions
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_il_updated_at ON institution_licenses;
CREATE TRIGGER trg_il_updated_at BEFORE UPDATE ON institution_licenses
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_pb_updated_at ON partner_banks;
CREATE TRIGGER trg_pb_updated_at BEFORE UPDATE ON partner_banks
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_rwa_updated_at ON real_world_accounts;
CREATE TRIGGER trg_rwa_updated_at BEFORE UPDATE ON real_world_accounts
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_coa_updated_at ON chart_of_accounts;
CREATE TRIGGER trg_coa_updated_at BEFORE UPDATE ON chart_of_accounts
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_je_updated_at ON journal_entries;
CREATE TRIGGER trg_je_updated_at BEFORE UPDATE ON journal_entries
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_wallet_updated_at ON wallets;
CREATE TRIGGER trg_wallet_updated_at BEFORE UPDATE ON wallets
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_is_updated_at ON institution_shareholders;
CREATE TRIGGER trg_is_updated_at BEFORE UPDATE ON institution_shareholders
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_ib_updated_at ON institution_branches;
CREATE TRIGGER trg_ib_updated_at BEFORE UPDATE ON institution_branches
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_wip_updated_at ON worker_institution_positions;
CREATE TRIGGER trg_wip_updated_at BEFORE UPDATE ON worker_institution_positions
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_ivs_updated_at ON identity_verification_sessions;
CREATE TRIGGER trg_ivs_updated_at BEFORE UPDATE ON identity_verification_sessions
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_uvl_updated_at ON user_verification_levels;
CREATE TRIGGER trg_uvl_updated_at BEFORE UPDATE ON user_verification_levels
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_promotion_updated_at ON promotions;
CREATE TRIGGER trg_promotion_updated_at BEFORE UPDATE ON promotions
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_consortium_updated_at ON consortiums;
CREATE TRIGGER trg_consortium_updated_at BEFORE UPDATE ON consortiums
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_crp_updated_at ON consortium_resource_pools;
CREATE TRIGGER trg_crp_updated_at BEFORE UPDATE ON consortium_resource_pools
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_bca_updated_at ON b2b_corporate_agreements;
CREATE TRIGGER trg_bca_updated_at BEFORE UPDATE ON b2b_corporate_agreements
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_igta_updated_at ON institution_government_tax_accounts;
CREATE TRIGGER trg_igta_updated_at BEFORE UPDATE ON institution_government_tax_accounts
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_tfp_updated_at ON tax_filing_periods;
CREATE TRIGGER trg_tfp_updated_at BEFORE UPDATE ON tax_filing_periods
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_ipt_updated_at ON institution_privilege_tiers;
CREATE TRIGGER trg_ipt_updated_at BEFORE UPDATE ON institution_privilege_tiers
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_rwam_updated_at ON real_world_account_movements;
CREATE TRIGGER trg_rwam_updated_at BEFORE UPDATE ON real_world_account_movements
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_gtr_updated_at ON government_tax_remittances;
CREATE TRIGGER trg_gtr_updated_at BEFORE UPDATE ON government_tax_remittances
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_system_commission_updated_at ON system_commissions;
CREATE TRIGGER trg_system_commission_updated_at BEFORE UPDATE ON system_commissions
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_er_updated_at ON escrow_records;
CREATE TRIGGER trg_er_updated_at BEFORE UPDATE ON escrow_records
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_wpc_updated_at ON worker_permission_catalog;
CREATE TRIGGER trg_wpc_updated_at BEFORE UPDATE ON worker_permission_catalog
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_sff_updated_at ON system_feature_flags;
CREATE TRIGGER trg_sff_updated_at BEFORE UPDATE ON system_feature_flags
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_ior_updated_at ON institution_operating_rules;
CREATE TRIGGER trg_ior_updated_at BEFORE UPDATE ON institution_operating_rules
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_tdar_updated_at ON transaction_disputes_and_refunds;
CREATE TRIGGER trg_tdar_updated_at BEFORE UPDATE ON transaction_disputes_and_refunds
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_complaint_updated_at ON complaints;
CREATE TRIGGER trg_complaint_updated_at BEFORE UPDATE ON complaints
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_rating_updated_at ON ratings;
CREATE TRIGGER trg_rating_updated_at BEFORE UPDATE ON ratings
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_udr_updated_at ON user_domain_reputations;
CREATE TRIGGER trg_udr_updated_at BEFORE UPDATE ON user_domain_reputations
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_wdr_updated_at ON worker_domain_reputations;
CREATE TRIGGER trg_wdr_updated_at BEFORE UPDATE ON worker_domain_reputations
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_idr_updated_at ON institution_domain_reputations;
CREATE TRIGGER trg_idr_updated_at BEFORE UPDATE ON institution_domain_reputations
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_fixed_asset_updated_at ON fixed_assets;
CREATE TRIGGER trg_fixed_asset_updated_at BEFORE UPDATE ON fixed_assets
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_cos_updated_at ON cash_outflow_slips;
CREATE TRIGGER trg_cos_updated_at BEFORE UPDATE ON cash_outflow_slips
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_listing_updated_at ON listings;
CREATE TRIGGER trg_listing_updated_at BEFORE UPDATE ON listings
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_psp_updated_at ON private_seller_profiles;
CREATE TRIGGER trg_psp_updated_at BEFORE UPDATE ON private_seller_profiles
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_lbs_updated_at ON listing_branch_stock;
CREATE TRIGGER trg_lbs_updated_at BEFORE UPDATE ON listing_branch_stock
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_mld_updated_at ON medical_listing_details;
CREATE TRIGGER trg_mld_updated_at BEFORE UPDATE ON medical_listing_details
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_reld_updated_at ON real_estate_listing_details;
CREATE TRIGGER trg_reld_updated_at BEFORE UPDATE ON real_estate_listing_details
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_fid_updated_at ON financial_instrument_details;
CREATE TRIGGER trg_fid_updated_at BEFORE UPDATE ON financial_instrument_details
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_bmd_updated_at ON betting_market_details;
CREATE TRIGGER trg_bmd_updated_at BEFORE UPDATE ON betting_market_details
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_mo_updated_at ON marketplace_orders;
CREATE TRIGGER trg_mo_updated_at BEFORE UPDATE ON marketplace_orders
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_bd_updated_at ON booking_details;
CREATE TRIGGER trg_bd_updated_at BEFORE UPDATE ON booking_details
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_cld_updated_at ON content_listing_details;
CREATE TRIGGER trg_cld_updated_at BEFORE UPDATE ON content_listing_details
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_sed_updated_at ON service_engagement_details;
CREATE TRIGGER trg_sed_updated_at BEFORE UPDATE ON service_engagement_details
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_epd_updated_at ON education_program_details;
CREATE TRIGGER trg_epd_updated_at BEFORE UPDATE ON education_program_details
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_lsd_updated_at ON logistics_shipment_details;
CREATE TRIGGER trg_lsd_updated_at BEFORE UPDATE ON logistics_shipment_details
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_sld_updated_at ON saas_license_details;
CREATE TRIGGER trg_sld_updated_at BEFORE UPDATE ON saas_license_details
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_raw_material_updated_at ON raw_materials;
CREATE TRIGGER trg_raw_material_updated_at BEFORE UPDATE ON raw_materials
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_rmbs_updated_at ON raw_material_branch_stock;
CREATE TRIGGER trg_rmbs_updated_at BEFORE UPDATE ON raw_material_branch_stock
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_pr_updated_at ON production_recipes;
CREATE TRIGGER trg_pr_updated_at BEFORE UPDATE ON production_recipes
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_ps_updated_at ON production_schedules;
CREATE TRIGGER trg_ps_updated_at BEFORE UPDATE ON production_schedules
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_production_run_updated_at ON production_runs;
CREATE TRIGGER trg_production_run_updated_at BEFORE UPDATE ON production_runs
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_cpd_updated_at ON custom_production_details;
CREATE TRIGGER trg_cpd_updated_at BEFORE UPDATE ON custom_production_details
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_dr_updated_at ON distributor_relationships;
CREATE TRIGGER trg_dr_updated_at BEFORE UPDATE ON distributor_relationships
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_ipd_updated_at ON insurance_product_details;
CREATE TRIGGER trg_ipd_updated_at BEFORE UPDATE ON insurance_product_details
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_insurance_policy_updated_at ON insurance_policies;
CREATE TRIGGER trg_insurance_policy_updated_at BEFORE UPDATE ON insurance_policies
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_insurance_claim_updated_at ON insurance_claims;
CREATE TRIGGER trg_insurance_claim_updated_at BEFORE UPDATE ON insurance_claims
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_social_posts_updated_at ON social_posts;
CREATE TRIGGER trg_social_posts_updated_at BEFORE UPDATE ON social_posts
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_dm_threads_updated_at ON direct_message_threads;
CREATE TRIGGER trg_dm_threads_updated_at BEFORE UPDATE ON direct_message_threads
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_shl_updated_at ON second_hand_listings;
CREATE TRIGGER trg_shl_updated_at BEFORE UPDATE ON second_hand_listings
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_gallery_updated_at ON user_gallery_photos;
CREATE TRIGGER trg_gallery_updated_at BEFORE UPDATE ON user_gallery_photos
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_follow_updated_at ON user_follows;
CREATE TRIGGER trg_follow_updated_at BEFORE UPDATE ON user_follows
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_comment_updated_at ON social_post_comments;
CREATE TRIGGER trg_comment_updated_at BEFORE UPDATE ON social_post_comments
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS trg_vb_updated_at ON voucher_batches;
CREATE TRIGGER trg_vb_updated_at BEFORE UPDATE ON voucher_batches
FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

COMMIT;