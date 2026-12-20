-- ============================================================================
-- 302_approval_compliance_triggers.sql
-- Onay motoru, uyum kontrolü, itibar, ayrıcalık, promosyon, konsorsiyum
-- iş kuralı trigger'ları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- Onay oyu öncesi hazırlık
DROP TRIGGER IF EXISTS trg_prepare_approval_vote ON approval_votes;
CREATE TRIGGER trg_prepare_approval_vote BEFORE INSERT ON approval_votes
FOR EACH ROW EXECUTE FUNCTION fn_prepare_approval_vote();

-- Onay oyu sonrası sayım
DROP TRIGGER IF EXISTS trg_process_approval_vote ON approval_votes;
CREATE TRIGGER trg_process_approval_vote AFTER INSERT ON approval_votes
FOR EACH ROW EXECUTE FUNCTION fn_process_approval_vote();

-- İtibar skoru senkronu
DROP TRIGGER IF EXISTS trg_sync_reputation_scores ON ratings;
CREATE TRIGGER trg_sync_reputation_scores AFTER INSERT OR UPDATE OF
    score, rating_status, target_type, target_user_id, target_institution_id, category_code ON ratings
FOR EACH ROW EXECUTE FUNCTION fn_sync_reputation_scores();

-- Kurum ayrıcalık değerlendirme
DROP TRIGGER IF EXISTS trg_evaluate_institution_privilege ON institution_domain_reputations;
CREATE TRIGGER trg_evaluate_institution_privilege
AFTER INSERT OR UPDATE OF average_score, compliance_score, total_rating_count
ON institution_domain_reputations FOR EACH ROW EXECUTE FUNCTION fn_trg_evaluate_institution_privilege();

-- Ayrıcalık grant değişmezliği
DROP TRIGGER IF EXISTS trg_guard_privilege_grant_change ON institution_privilege_grants;
CREATE TRIGGER trg_guard_privilege_grant_change BEFORE UPDATE OR DELETE ON institution_privilege_grants
FOR EACH ROW EXECUTE FUNCTION fn_guard_privilege_grant_change();

-- Değerlendirme moderasyonu çıkar çatışması
DROP TRIGGER IF EXISTS trg_check_rating_moderation_conflict ON ratings;
CREATE TRIGGER trg_check_rating_moderation_conflict
BEFORE UPDATE OF rating_status, moderated_by_user_id, moderation_reason ON ratings
FOR EACH ROW EXECUTE FUNCTION fn_check_rating_moderation_conflict();

-- Promosyon oluşturma çıkar çatışması
DROP TRIGGER IF EXISTS trg_check_promotion_conflict ON promotions;
CREATE TRIGGER trg_check_promotion_conflict
BEFORE INSERT OR UPDATE OF created_by_user_id, issuer_institution_id, target_institution_ids ON promotions
FOR EACH ROW EXECUTE FUNCTION fn_check_promotion_conflict();

-- Promosyon limit doğrulama
DROP TRIGGER IF EXISTS trg_validate_promo_limits ON promotion_redemptions;
CREATE TRIGGER trg_validate_promo_limits BEFORE INSERT ON promotion_redemptions
FOR EACH ROW EXECUTE FUNCTION fn_validate_promotion_limits();

-- Promosyon kullanım sayacı
DROP TRIGGER IF EXISTS trg_track_promo_usage ON promotion_redemptions;
CREATE TRIGGER trg_track_promo_usage AFTER INSERT OR DELETE ON promotion_redemptions
FOR EACH ROW EXECUTE FUNCTION fn_track_promotion_usage();

-- Uyum kontrolü çıkar çatışması
DROP TRIGGER IF EXISTS trg_check_compliance_conflict ON institution_compliance_checks;
CREATE TRIGGER trg_check_compliance_conflict BEFORE INSERT ON institution_compliance_checks
FOR EACH ROW EXECUTE FUNCTION fn_check_compliance_conflict();

-- Konsorsiyum kaynak kullanım doğrulaması
DROP TRIGGER IF EXISTS trg_check_b2b_agreement_validity ON consortium_resource_usage;
DROP TRIGGER IF EXISTS trg_validate_resource_usage ON consortium_resource_usage;
CREATE TRIGGER trg_validate_resource_usage BEFORE INSERT OR UPDATE ON consortium_resource_usage
FOR EACH ROW EXECUTE FUNCTION fn_validate_resource_usage();

-- Konsorsiyum havuz kapasite güncelleme
DROP TRIGGER IF EXISTS trg_deduct_pool_capacity ON consortium_resource_usage;
CREATE TRIGGER trg_deduct_pool_capacity
AFTER INSERT OR UPDATE OF pool_id, requested_amount, consortium_resource_usage_status OR DELETE
ON consortium_resource_usage FOR EACH ROW EXECUTE FUNCTION fn_update_resource_pool_capacity();

COMMIT;