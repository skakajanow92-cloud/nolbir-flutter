-- ============================================================================
-- 301_prevent_hard_delete_triggers.sql
-- Fiziksel silme engeli trigger'ları (tüm tablolar).
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- ─── ÇEKİRDEK TABLOLAR ───
DROP TRIGGER IF EXISTS trg_prevent_delete_sync_outbox ON sync_outbox;
CREATE TRIGGER trg_prevent_delete_sync_outbox BEFORE DELETE ON sync_outbox
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_audit_log ON audit_logs;
CREATE TRIGGER trg_prevent_delete_audit_log BEFORE DELETE ON audit_logs
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_supported_currency ON supported_currencies;
CREATE TRIGGER trg_prevent_delete_supported_currency BEFORE DELETE ON supported_currencies
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_gta ON government_tax_authorities;
CREATE TRIGGER trg_prevent_delete_gta BEFORE DELETE ON government_tax_authorities
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_user ON users;
CREATE TRIGGER trg_prevent_delete_user BEFORE DELETE ON users
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_trar ON tax_rates_and_rules;
CREATE TRIGGER trg_prevent_delete_trar BEFORE DELETE ON tax_rates_and_rules
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_genesis_audit_log ON genesis_audit_log;
CREATE TRIGGER trg_prevent_delete_genesis_audit_log BEFORE DELETE ON genesis_audit_log
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── ONAY TABLOLARI ───
DROP TRIGGER IF EXISTS trg_prevent_delete_approval ON approvals;
CREATE TRIGGER trg_prevent_delete_approval BEFORE DELETE ON approvals
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_aev ON approval_eligible_voters;
CREATE TRIGGER trg_prevent_delete_aev BEFORE DELETE ON approval_eligible_voters
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_approval_vote ON approval_votes;
CREATE TRIGGER trg_prevent_delete_approval_vote BEFORE DELETE ON approval_votes
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_mqtt_acl ON mqtt_acl;
CREATE TRIGGER trg_prevent_delete_mqtt_acl BEFORE DELETE ON mqtt_acl
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_mqtt_user ON mqtt_user;
CREATE TRIGGER trg_prevent_delete_mqtt_user BEFORE DELETE ON mqtt_user
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_worker ON workers;
CREATE TRIGGER trg_prevent_delete_worker BEFORE DELETE ON workers
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── MEDYA + KURUM ───
DROP TRIGGER IF EXISTS trg_prevent_delete_media_asset ON media_assets;
CREATE TRIGGER trg_prevent_delete_media_asset BEFORE DELETE ON media_assets
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_institution ON institutions;
CREATE TRIGGER trg_prevent_delete_institution BEFORE DELETE ON institutions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- DÜZELTME: lisense → license
DROP TRIGGER IF EXISTS trg_prevent_delete_license_type ON license_types;
CREATE TRIGGER trg_prevent_delete_license_type BEFORE DELETE ON license_types
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_institution_license ON institution_licenses;
CREATE TRIGGER trg_prevent_delete_institution_license BEFORE DELETE ON institution_licenses
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_partner_bank ON partner_banks;
CREATE TRIGGER trg_prevent_delete_partner_bank BEFORE DELETE ON partner_banks
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── MUHASEBE + CÜZDAN ───
DROP TRIGGER IF EXISTS trg_prevent_delete_rwa ON real_world_accounts;
CREATE TRIGGER trg_prevent_delete_rwa BEFORE DELETE ON real_world_accounts
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_coa ON chart_of_accounts;
CREATE TRIGGER trg_prevent_delete_coa BEFORE DELETE ON chart_of_accounts
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_journal_entry ON journal_entries;
CREATE TRIGGER trg_prevent_delete_journal_entry BEFORE DELETE ON journal_entries
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_jel ON journal_entry_lines;
CREATE TRIGGER trg_prevent_delete_jel BEFORE DELETE ON journal_entry_lines
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_ucd ON user_country_documents;
CREATE TRIGGER trg_prevent_delete_ucd BEFORE DELETE ON user_country_documents
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_wallet ON wallets;
CREATE TRIGGER trg_prevent_delete_wallet BEFORE DELETE ON wallets
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_transaction ON transactions;
CREATE TRIGGER trg_prevent_delete_transaction BEFORE DELETE ON transactions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_jrt ON jurisdiction_rule_types;
CREATE TRIGGER trg_prevent_delete_jrt BEFORE DELETE ON jurisdiction_rule_types
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_jurisdiction_rule ON jurisdiction_rules;
CREATE TRIGGER trg_prevent_delete_jurisdiction_rule BEFORE DELETE ON jurisdiction_rules
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── KURUM ORTAKLIK + ŞUBE + POZİSYON ───
DROP TRIGGER IF EXISTS trg_prevent_delete_ins_shareholder ON institution_shareholders;
CREATE TRIGGER trg_prevent_delete_ins_shareholder BEFORE DELETE ON institution_shareholders
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_ism ON institution_sla_metrics;
CREATE TRIGGER trg_prevent_delete_ism BEFORE DELETE ON institution_sla_metrics
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_inst_branch ON institution_branches;
CREATE TRIGGER trg_prevent_delete_inst_branch BEFORE DELETE ON institution_branches
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_wip ON worker_institution_positions;
CREATE TRIGGER trg_prevent_delete_wip BEFORE DELETE ON worker_institution_positions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── DOĞRULAMA ───
DROP TRIGGER IF EXISTS trg_prevent_delete_ivs ON identity_verification_sessions;
CREATE TRIGGER trg_prevent_delete_ivs BEFORE DELETE ON identity_verification_sessions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_uvl ON user_verification_levels;
CREATE TRIGGER trg_prevent_delete_uvl BEFORE DELETE ON user_verification_levels
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_verf_requirement ON verification_requirements;
CREATE TRIGGER trg_prevent_delete_verf_requirement BEFORE DELETE ON verification_requirements
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── PROMOSYON + KONSORSİYUM ───
DROP TRIGGER IF EXISTS trg_prevent_delete_promotion ON promotions;
CREATE TRIGGER trg_prevent_delete_promotion BEFORE DELETE ON promotions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_prom_redemption ON promotion_redemptions;
CREATE TRIGGER trg_prevent_delete_prom_redemption BEFORE DELETE ON promotion_redemptions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_consortium ON consortiums;
CREATE TRIGGER trg_prevent_delete_consortium BEFORE DELETE ON consortiums
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_consortium_member ON consortium_members;
CREATE TRIGGER trg_prevent_delete_consortium_member BEFORE DELETE ON consortium_members
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_crp ON consortium_resource_pools;
CREATE TRIGGER trg_prevent_delete_crp BEFORE DELETE ON consortium_resource_pools
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_bca ON b2b_corporate_agreements;
CREATE TRIGGER trg_prevent_delete_bca BEFORE DELETE ON b2b_corporate_agreements
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_cru ON consortium_resource_usage;
CREATE TRIGGER trg_prevent_delete_cru BEFORE DELETE ON consortium_resource_usage
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── VERGİ ───
DROP TRIGGER IF EXISTS trg_prevent_delete_igta ON institution_government_tax_accounts;
CREATE TRIGGER trg_prevent_delete_igta BEFORE DELETE ON institution_government_tax_accounts
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_tfp ON tax_filing_periods;
CREATE TRIGGER trg_prevent_delete_tfp BEFORE DELETE ON tax_filing_periods
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_tax_accrual ON tax_accruals;
CREATE TRIGGER trg_prevent_delete_tax_accrual BEFORE DELETE ON tax_accruals
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── AYRICALIK ───
DROP TRIGGER IF EXISTS trg_prevent_delete_ipt ON institution_privilege_tiers;
CREATE TRIGGER trg_prevent_delete_ipt BEFORE DELETE ON institution_privilege_tiers
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_ipg ON institution_privilege_grants;
CREATE TRIGGER trg_prevent_delete_ipg BEFORE DELETE ON institution_privilege_grants
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── BAŞVURULAR ───
DROP TRIGGER IF EXISTS trg_prevent_delete_ifa ON institution_formation_applications;
CREATE TRIGGER trg_prevent_delete_ifa BEFORE DELETE ON institution_formation_applications
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_iba ON institution_branch_applications;
CREATE TRIGGER trg_prevent_delete_iba BEFORE DELETE ON institution_branch_applications
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_ibp ON institution_business_permits;
CREATE TRIGGER trg_prevent_delete_ibp BEFORE DELETE ON institution_business_permits
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── BORDRO + KÂR DAĞITIMI ───
DROP TRIGGER IF EXISTS trg_prevent_delete_payroll_run ON payroll_runs;
CREATE TRIGGER trg_prevent_delete_payroll_run BEFORE DELETE ON payroll_runs
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_payroll_line ON payroll_lines;
CREATE TRIGGER trg_prevent_delete_payroll_line BEFORE DELETE ON payroll_lines
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_profit_distribution ON profit_distributions;
CREATE TRIGGER trg_prevent_delete_profit_distribution BEFORE DELETE ON profit_distributions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_pdl ON profit_distribution_lines;
CREATE TRIGGER trg_prevent_delete_pdl BEFORE DELETE ON profit_distribution_lines
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── BANKA + MEVDUAT + VERGİ ÖDEME ───
DROP TRIGGER IF EXISTS trg_prevent_delete_rwam ON real_world_account_movements;
CREATE TRIGGER trg_prevent_delete_rwam BEFORE DELETE ON real_world_account_movements
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_idr ON institution_deposit_requests;
CREATE TRIGGER trg_prevent_delete_idr BEFORE DELETE ON institution_deposit_requests
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_rr ON reserve_reconciliations;
CREATE TRIGGER trg_prevent_delete_rr BEFORE DELETE ON reserve_reconciliations
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_gtr ON government_tax_remittances;
CREATE TRIGGER trg_prevent_delete_gtr BEFORE DELETE ON government_tax_remittances
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── KUPON + KOMİSYON + ESCROW ───
DROP TRIGGER IF EXISTS trg_prevent_delete_voucher_batch ON voucher_batches;
CREATE TRIGGER trg_prevent_delete_voucher_batch BEFORE DELETE ON voucher_batches
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_voucher ON vouchers;
CREATE TRIGGER trg_prevent_delete_voucher BEFORE DELETE ON vouchers
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_system_commission ON system_commissions;
CREATE TRIGGER trg_prevent_delete_system_commission BEFORE DELETE ON system_commissions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_wallet_hold ON wallet_holds;
CREATE TRIGGER trg_prevent_delete_wallet_hold BEFORE DELETE ON wallet_holds
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_escrow_record ON escrow_records;
CREATE TRIGGER trg_prevent_delete_escrow_record BEFORE DELETE ON escrow_records
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── YETKİ ───
DROP TRIGGER IF EXISTS trg_prevent_delete_wpc ON worker_permission_catalog;
CREATE TRIGGER trg_prevent_delete_wpc BEFORE DELETE ON worker_permission_catalog
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_wpp ON worker_position_permissions;
CREATE TRIGGER trg_prevent_delete_wpp BEFORE DELETE ON worker_position_permissions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_gar ON gdpr_anonymization_requests;
CREATE TRIGGER trg_prevent_delete_gar BEFORE DELETE ON gdpr_anonymization_requests
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_sff ON system_feature_flags;
CREATE TRIGGER trg_prevent_delete_sff BEFORE DELETE ON system_feature_flags
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── DÖVİZ + KOMİSYON ───
DROP TRIGGER IF EXISTS trg_prevent_delete_ers ON exchange_rate_sources;
CREATE TRIGGER trg_prevent_delete_ers BEFORE DELETE ON exchange_rate_sources
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_cer ON currency_exchange_rates;
CREATE TRIGGER trg_prevent_delete_cer BEFORE DELETE ON currency_exchange_rates
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_cc ON currency_conversions;
CREATE TRIGGER trg_prevent_delete_cc BEFORE DELETE ON currency_conversions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_cr ON commission_rules;
CREATE TRIGGER trg_prevent_delete_cr BEFORE DELETE ON commission_rules
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_tc ON transaction_commissions;
CREATE TRIGGER trg_prevent_delete_tc BEFORE DELETE ON transaction_commissions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── UYUM + ŞİKAYET ───
DROP TRIGGER IF EXISTS trg_prevent_delete_ior ON institution_operating_rules;
CREATE TRIGGER trg_prevent_delete_ior BEFORE DELETE ON institution_operating_rules
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_icc ON institution_compliance_checks;
CREATE TRIGGER trg_prevent_delete_icc BEFORE DELETE ON institution_compliance_checks
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_tdar ON transaction_disputes_and_refunds;
CREATE TRIGGER trg_prevent_delete_tdar BEFORE DELETE ON transaction_disputes_and_refunds
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_complaint ON complaints;
CREATE TRIGGER trg_prevent_delete_complaint BEFORE DELETE ON complaints
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- DÜZELTME: compaign → campaign
DROP TRIGGER IF EXISTS trg_prevent_delete_notification_campaign ON notification_campaigns;
CREATE TRIGGER trg_prevent_delete_notification_campaign BEFORE DELETE ON notification_campaigns
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_notification_delivery ON notification_deliveries;
CREATE TRIGGER trg_prevent_delete_notification_delivery BEFORE DELETE ON notification_deliveries
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── İTİBAR ───
DROP TRIGGER IF EXISTS trg_prevent_delete_rating ON ratings;
CREATE TRIGGER trg_prevent_delete_rating BEFORE DELETE ON ratings
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_udr ON user_domain_reputations;
CREATE TRIGGER trg_prevent_delete_udr BEFORE DELETE ON user_domain_reputations
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_wdr ON worker_domain_reputations;
CREATE TRIGGER trg_prevent_delete_wdr BEFORE DELETE ON worker_domain_reputations
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_idr ON institution_domain_reputations;
CREATE TRIGGER trg_prevent_delete_idr BEFORE DELETE ON institution_domain_reputations
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── ORTAKLIK + İŞE ALIM + ÇIKIŞ ───
DROP TRIGGER IF EXISTS trg_prevent_delete_ipad ON institution_partner_application_details;
CREATE TRIGGER trg_prevent_delete_ipad BEFORE DELETE ON institution_partner_application_details
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_iea ON institution_employment_applications;
CREATE TRIGGER trg_prevent_delete_iea BEFORE DELETE ON institution_employment_applications
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_iped ON institution_partner_exit_details;
CREATE TRIGGER trg_prevent_delete_iped BEFORE DELETE ON institution_partner_exit_details
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── MADDİ VARLIK + SERMAYE ───
DROP TRIGGER IF EXISTS trg_prevent_delete_fixed_asset ON fixed_assets;
CREATE TRIGGER trg_prevent_delete_fixed_asset BEFORE DELETE ON fixed_assets
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_fad ON fixed_asset_documents;
CREATE TRIGGER trg_prevent_delete_fad BEFORE DELETE ON fixed_asset_documents
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_fav ON fixed_asset_valuations;
CREATE TRIGGER trg_prevent_delete_fav BEFORE DELETE ON fixed_asset_valuations
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_iccon ON institution_capital_contributions;
CREATE TRIGGER trg_prevent_delete_iccon BEFORE DELETE ON institution_capital_contributions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── HESAPLAŞMA + UYUŞMAZLIK ───
DROP TRIGGER IF EXISTS trg_prevent_delete_ies ON institution_exit_settlements;
CREATE TRIGGER trg_prevent_delete_ies BEFORE DELETE ON institution_exit_settlements
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_dispute ON disputes;
CREATE TRIGGER trg_prevent_delete_dispute BEFORE DELETE ON disputes
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_dispute_party ON dispute_parties;
CREATE TRIGGER trg_prevent_delete_dispute_party BEFORE DELETE ON dispute_parties
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_dispute_event ON dispute_events;
CREATE TRIGGER trg_prevent_delete_dispute_event BEFORE DELETE ON dispute_events
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_dispute_arbitrator ON dispute_arbitrators;
CREATE TRIGGER trg_prevent_delete_dispute_arbitrator BEFORE DELETE ON dispute_arbitrators
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_dispute_award ON dispute_awards;
CREATE TRIGGER trg_prevent_delete_dispute_award BEFORE DELETE ON dispute_awards
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_iesl ON institution_exit_settlement_lines;
CREATE TRIGGER trg_prevent_delete_iesl BEFORE DELETE ON institution_exit_settlement_lines
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_iews ON institution_exit_wallet_sweeps;
CREATE TRIGGER trg_prevent_delete_iews BEFORE DELETE ON institution_exit_wallet_sweeps
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── KAPANIŞ ───
DROP TRIGGER IF EXISTS trg_prevent_delete_ica ON institution_closure_applications;
CREATE TRIGGER trg_prevent_delete_ica BEFORE DELETE ON institution_closure_applications
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_icdl ON institution_closure_distribution_log;
CREATE TRIGGER trg_prevent_delete_icdl BEFORE DELETE ON institution_closure_distribution_log
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_ibcd ON institution_branch_closure_details;
CREATE TRIGGER trg_prevent_delete_ibcd BEFORE DELETE ON institution_branch_closure_details
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── FİNANSAL TALEPLER ───
DROP TRIGGER IF EXISTS trg_prevent_delete_financial_request ON financial_requests;
CREATE TRIGGER trg_prevent_delete_financial_request BEFORE DELETE ON financial_requests
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_withdrawal_request ON withdrawal_requests;
CREATE TRIGGER trg_prevent_delete_withdrawal_request BEFORE DELETE ON withdrawal_requests
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_cos ON cash_outflow_slips;
CREATE TRIGGER trg_prevent_delete_cos BEFORE DELETE ON cash_outflow_slips
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── OTURUM + KURAL ───
DROP TRIGGER IF EXISTS trg_prevent_delete_auth_session ON auth_sessions;
CREATE TRIGGER trg_prevent_delete_auth_session BEFORE DELETE ON auth_sessions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_ccr ON category_country_rules;
CREATE TRIGGER trg_prevent_delete_ccr BEFORE DELETE ON category_country_rules
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── İLAN + STOK ───
DROP TRIGGER IF EXISTS trg_prevent_delete_listing ON listings;
CREATE TRIGGER trg_prevent_delete_listing BEFORE DELETE ON listings
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_psp ON private_seller_profiles;
CREATE TRIGGER trg_prevent_delete_psp BEFORE DELETE ON private_seller_profiles
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_lbs ON listing_branch_stock;
CREATE TRIGGER trg_prevent_delete_lbs BEFORE DELETE ON listing_branch_stock
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_stock_movement ON stock_movements;
CREATE TRIGGER trg_prevent_delete_stock_movement BEFORE DELETE ON stock_movements
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_pos_session ON pos_sessions;
CREATE TRIGGER trg_prevent_delete_pos_session BEFORE DELETE ON pos_sessions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_pcm ON pos_cash_movements;
CREATE TRIGGER trg_prevent_delete_pcm BEFORE DELETE ON pos_cash_movements
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── İLAN DETAYLARI ───
DROP TRIGGER IF EXISTS trg_prevent_delete_listing_media ON listing_media;
CREATE TRIGGER trg_prevent_delete_listing_media BEFORE DELETE ON listing_media
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_mld ON medical_listing_details;
CREATE TRIGGER trg_prevent_delete_mld BEFORE DELETE ON medical_listing_details
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_reld ON real_estate_listing_details;
CREATE TRIGGER trg_prevent_delete_reld BEFORE DELETE ON real_estate_listing_details
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_fid ON financial_instrument_details;
CREATE TRIGGER trg_prevent_delete_fid BEFORE DELETE ON financial_instrument_details
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_bmd ON betting_market_details;
CREATE TRIGGER trg_prevent_delete_bmd BEFORE DELETE ON betting_market_details
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── SÖZLEŞME + SİPARİŞ ───
DROP TRIGGER IF EXISTS trg_prevent_delete_digital_contract ON digital_contracts;
CREATE TRIGGER trg_prevent_delete_digital_contract BEFORE DELETE ON digital_contracts
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_contract_acceptancy ON contract_acceptances;
CREATE TRIGGER trg_prevent_delete_contract_acceptancy BEFORE DELETE ON contract_acceptances
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_marketplace_order ON marketplace_orders;
CREATE TRIGGER trg_prevent_delete_marketplace_order BEFORE DELETE ON marketplace_orders
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_order_item ON order_items;
CREATE TRIGGER trg_prevent_delete_order_item BEFORE DELETE ON order_items
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── BAHİS ───
DROP TRIGGER IF EXISTS trg_prevent_delete_boh ON betting_odds_history;
CREATE TRIGGER trg_prevent_delete_boh BEFORE DELETE ON betting_odds_history
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_bw ON betting_wagers;
CREATE TRIGGER trg_prevent_delete_bw BEFORE DELETE ON betting_wagers
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── REZERVASYON + İÇERİK + HİZMET + EĞİTİM ───
DROP TRIGGER IF EXISTS trg_prevent_delete_bas ON booking_availability_slots;
CREATE TRIGGER trg_prevent_delete_bas BEFORE DELETE ON booking_availability_slots
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_booking_detail ON booking_details;
CREATE TRIGGER trg_prevent_delete_booking_detail BEFORE DELETE ON booking_details
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_cld ON content_listing_details;
CREATE TRIGGER trg_prevent_delete_cld BEFORE DELETE ON content_listing_details
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_clt ON content_listing_territories;
CREATE TRIGGER trg_prevent_delete_clt BEFORE DELETE ON content_listing_territories
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_cwl ON content_view_licenses;
CREATE TRIGGER trg_prevent_delete_cwl BEFORE DELETE ON content_view_licenses
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_sed ON service_engagement_details;
CREATE TRIGGER trg_prevent_delete_sed BEFORE DELETE ON service_engagement_details
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_sem ON service_engagement_milestones;
CREATE TRIGGER trg_prevent_delete_sem BEFORE DELETE ON service_engagement_milestones
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_epd ON education_program_details;
CREATE TRIGGER trg_prevent_delete_epd BEFORE DELETE ON education_program_details
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_ee ON education_enrollments;
CREATE TRIGGER trg_prevent_delete_ee BEFORE DELETE ON education_enrollments
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── LOJİSTİK + SAAS + HOSTING ───
DROP TRIGGER IF EXISTS trg_prevent_delete_lsd ON logistics_shipment_details;
CREATE TRIGGER trg_prevent_delete_lsd BEFORE DELETE ON logistics_shipment_details
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_lse ON logistics_status_events;
CREATE TRIGGER trg_prevent_delete_lse BEFORE DELETE ON logistics_status_events
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_sld ON saas_license_details;
CREATE TRIGGER trg_prevent_delete_sld BEFORE DELETE ON saas_license_details
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_sas ON saas_active_subscriptions;
CREATE TRIGGER trg_prevent_delete_sas BEFORE DELETE ON saas_active_subscriptions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_sss ON saas_subscription_seats;
CREATE TRIGGER trg_prevent_delete_sss BEFORE DELETE ON saas_subscription_seats
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_hrs ON hosting_resource_subscriptions;
CREATE TRIGGER trg_prevent_delete_hrs BEFORE DELETE ON hosting_resource_subscriptions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_sc ON subscription_charges;
CREATE TRIGGER trg_prevent_delete_sc BEFORE DELETE ON subscription_charges
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── HAMMADDE + ÜRETİM ───
DROP TRIGGER IF EXISTS trg_prevent_delete_raw_material ON raw_materials;
CREATE TRIGGER trg_prevent_delete_raw_material BEFORE DELETE ON raw_materials
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_rmbs ON raw_material_branch_stock;
CREATE TRIGGER trg_prevent_delete_rmbs BEFORE DELETE ON raw_material_branch_stock
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_rmm ON raw_material_movements;
CREATE TRIGGER trg_prevent_delete_rmm BEFORE DELETE ON raw_material_movements
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_pr ON production_recipes;
CREATE TRIGGER trg_prevent_delete_pr BEFORE DELETE ON production_recipes
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_prc ON production_recipe_components;
CREATE TRIGGER trg_prevent_delete_prc BEFORE DELETE ON production_recipe_components
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_production_schedule ON production_schedules;
CREATE TRIGGER trg_prevent_delete_production_schedule BEFORE DELETE ON production_schedules
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_production_run ON production_runs;
CREATE TRIGGER trg_prevent_delete_production_run BEFORE DELETE ON production_runs
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- DÜZELTME: ikinci trg_prevent_delete_prc → production_run_consumption
DROP TRIGGER IF EXISTS trg_prevent_delete_production_run_consumption ON production_run_consumptions;
CREATE TRIGGER trg_prevent_delete_production_run_consumption BEFORE DELETE ON production_run_consumptions
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_cpd ON custom_production_details;
CREATE TRIGGER trg_prevent_delete_cpd BEFORE DELETE ON custom_production_details
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- ─── DAĞITIM + SİGORTA ───
DROP TRIGGER IF EXISTS trg_prevent_delete_dr ON distributor_relationships;
CREATE TRIGGER trg_prevent_delete_dr BEFORE DELETE ON distributor_relationships
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_dssl ON distributor_stock_sync_log;
CREATE TRIGGER trg_prevent_delete_dssl BEFORE DELETE ON distributor_stock_sync_log
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_ipd ON insurance_product_details;
CREATE TRIGGER trg_prevent_delete_ipd BEFORE DELETE ON insurance_product_details
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_insurance_policy ON insurance_policies;
CREATE TRIGGER trg_prevent_delete_insurance_policy BEFORE DELETE ON insurance_policies
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_ipb ON insurance_policy_beneficiaries;
CREATE TRIGGER trg_prevent_delete_ipb BEFORE DELETE ON insurance_policy_beneficiaries
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_ipp ON insurance_premium_payments;
CREATE TRIGGER trg_prevent_delete_ipp BEFORE DELETE ON insurance_premium_payments
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_insurance_claim ON insurance_claims;
CREATE TRIGGER trg_prevent_delete_insurance_claim BEFORE DELETE ON insurance_claims
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_ice ON insurance_claim_evidence;
CREATE TRIGGER trg_prevent_delete_ice BEFORE DELETE ON insurance_claim_evidence
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

-- DÜZELTME: ikinci trg_prevent_delete_ica → insurance_claim_adjudication
DROP TRIGGER IF EXISTS trg_prevent_delete_insurance_claim_adjudication ON insurance_claim_adjudications;
CREATE TRIGGER trg_prevent_delete_insurance_claim_adjudication BEFORE DELETE ON insurance_claim_adjudications
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

DROP TRIGGER IF EXISTS trg_prevent_delete_icp ON insurance_claim_payouts;
CREATE TRIGGER trg_prevent_delete_icp BEFORE DELETE ON insurance_claim_payouts
FOR EACH ROW EXECUTE FUNCTION prevent_hard_delete();

COMMIT;