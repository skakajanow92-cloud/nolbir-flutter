-- ============================================================================
-- 305_social_verification_triggers.sql
-- Sosyal medya, DM, kanal, arkadaşlık, doğrulama, izin, eğitim, lojistik
-- ve sync trigger'ları.
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS nolbir_flutter;
SET search_path TO nolbir_flutter;

-- ─── OTURUM + DOĞRULAMA ───
DROP TRIGGER IF EXISTS trg_users_revoke_sessions_on_deactivation ON users;
CREATE TRIGGER trg_users_revoke_sessions_on_deactivation AFTER UPDATE OF is_active ON users
FOR EACH ROW WHEN (OLD.is_active AND NOT NEW.is_active) EXECUTE FUNCTION fn_trg_revoke_sessions_on_user_deactivation();

DROP TRIGGER IF EXISTS trg_a1_on_email_verified ON email_verifications;
CREATE TRIGGER trg_a1_on_email_verified AFTER UPDATE OF verified_at ON email_verifications
FOR EACH ROW EXECUTE FUNCTION fn_emit_a1_on_email_verified();

DROP TRIGGER IF EXISTS trg_a2_on_phone_verified ON phone_verifications;
CREATE TRIGGER trg_a2_on_phone_verified AFTER UPDATE OF verified_at ON phone_verifications
FOR EACH ROW EXECUTE FUNCTION fn_emit_a2_on_phone_verified();

DROP TRIGGER IF EXISTS trg_guard_verification_level ON user_verification_levels;
CREATE TRIGGER trg_guard_verification_level BEFORE INSERT ON user_verification_levels
FOR EACH ROW EXECUTE FUNCTION fn_guard_verification_level_insert();

DROP TRIGGER IF EXISTS trg_validate_identity_session ON identity_verification_sessions;
CREATE TRIGGER trg_validate_identity_session BEFORE INSERT OR UPDATE ON identity_verification_sessions
FOR EACH ROW EXECUTE FUNCTION fn_validate_identity_session();

-- ─── MEDYA ───
DROP TRIGGER IF EXISTS trg_media_assets_before_insert ON media_assets;
CREATE TRIGGER trg_media_assets_before_insert BEFORE INSERT ON media_assets
FOR EACH ROW EXECUTE FUNCTION fn_media_assets_before_insert();

DROP TRIGGER IF EXISTS trg_enforce_single_profile_photo ON media_assets;
CREATE TRIGGER trg_enforce_single_profile_photo AFTER INSERT OR UPDATE OF media_status ON media_assets
FOR EACH ROW WHEN (NEW.category = 23) EXECUTE FUNCTION fn_enforce_single_profile_photo();

DROP TRIGGER IF EXISTS trg_enqueue_profile_photo_verification ON media_assets;
CREATE TRIGGER trg_enqueue_profile_photo_verification AFTER INSERT OR UPDATE OF media_status ON media_assets
FOR EACH ROW WHEN (NEW.category = 23 AND NEW.media_status = 1)
EXECUTE FUNCTION fn_enqueue_profile_photo_verification();

-- ─── SOSYAL MEDYA ───
DROP TRIGGER IF EXISTS trg_increment_story_view_count ON social_story_views;
CREATE TRIGGER trg_increment_story_view_count AFTER INSERT ON social_story_views
FOR EACH ROW EXECUTE FUNCTION fn_increment_story_view_count();

DROP TRIGGER IF EXISTS trg_gallery_slot_limit ON user_gallery_photos;
CREATE TRIGGER trg_gallery_slot_limit BEFORE INSERT OR UPDATE OF slot_status ON user_gallery_photos
FOR EACH ROW EXECUTE FUNCTION fn_check_gallery_slot_limit();

DROP TRIGGER IF EXISTS trg_increment_post_like_count ON social_post_likes;
CREATE TRIGGER trg_increment_post_like_count AFTER INSERT OR DELETE ON social_post_likes
FOR EACH ROW EXECUTE FUNCTION fn_increment_post_like_count();

DROP TRIGGER IF EXISTS trg_sync_post_comment_count ON social_post_comments;
CREATE TRIGGER trg_sync_post_comment_count AFTER INSERT OR UPDATE OF comment_status OR DELETE ON social_post_comments
FOR EACH ROW EXECUTE FUNCTION fn_sync_post_comment_count();

DROP TRIGGER IF EXISTS trg_increment_post_view_count ON social_post_views;
CREATE TRIGGER trg_increment_post_view_count AFTER INSERT ON social_post_views
FOR EACH ROW EXECUTE FUNCTION fn_increment_post_view_count();

DROP TRIGGER IF EXISTS trg_emit_follow_notification ON user_follows;
CREATE TRIGGER trg_emit_follow_notification AFTER INSERT OR UPDATE OF follow_status ON user_follows
FOR EACH ROW EXECUTE FUNCTION fn_emit_follow_notification();

DROP TRIGGER IF EXISTS trg_emit_like_notification ON social_post_likes;
CREATE TRIGGER trg_emit_like_notification AFTER INSERT ON social_post_likes
FOR EACH ROW EXECUTE FUNCTION fn_emit_like_notification();

DROP TRIGGER IF EXISTS trg_emit_comment_notification ON social_post_comments;
CREATE TRIGGER trg_emit_comment_notification AFTER INSERT ON social_post_comments
FOR EACH ROW EXECUTE FUNCTION fn_emit_comment_notification();

-- ─── DM + ARKADAŞLIK ───
DROP TRIGGER IF EXISTS trg_emit_dm_notification ON direct_messages;
CREATE TRIGGER trg_emit_dm_notification AFTER INSERT ON direct_messages
FOR EACH ROW EXECUTE FUNCTION fn_emit_dm_notification();

DROP TRIGGER IF EXISTS trg_process_friendship_swipe ON friendship_swipes;
CREATE TRIGGER trg_process_friendship_swipe
AFTER INSERT OR UPDATE OF action ON friendship_swipes
FOR EACH ROW EXECUTE FUNCTION fn_process_friendship_swipe();

DROP TRIGGER IF EXISTS trg_emit_friend_match_notification ON friendships;
CREATE TRIGGER trg_emit_friend_match_notification
AFTER INSERT OR UPDATE OF status ON friendships
FOR EACH ROW EXECUTE FUNCTION fn_emit_friend_match_notification();

-- ─── KANAL ───
DROP TRIGGER IF EXISTS trg_emit_channel_subscription_notification ON channel_subscriptions;
CREATE TRIGGER trg_emit_channel_subscription_notification
AFTER INSERT ON channel_subscriptions
FOR EACH ROW EXECUTE FUNCTION fn_emit_channel_subscription_notification();

DROP TRIGGER IF EXISTS trg_sync_playlist_item_count ON channel_playlist_items;
CREATE TRIGGER trg_sync_playlist_item_count
AFTER INSERT OR DELETE ON channel_playlist_items
FOR EACH ROW EXECUTE FUNCTION fn_sync_playlist_item_count();

DROP TRIGGER IF EXISTS trg_sync_channel_video_count ON channel_videos;
CREATE TRIGGER trg_sync_channel_video_count
AFTER INSERT OR UPDATE OF video_status OR DELETE ON channel_videos
FOR EACH ROW EXECUTE FUNCTION fn_sync_channel_video_count();

DROP TRIGGER IF EXISTS trg_sync_channel_subscriber_count ON channel_subscriptions;
CREATE TRIGGER trg_sync_channel_subscriber_count
AFTER INSERT OR DELETE ON channel_subscriptions
FOR EACH ROW EXECUTE FUNCTION fn_sync_channel_subscriber_count();

-- ─── İZİN / YETKİ ───
DROP TRIGGER IF EXISTS trg_check_permission_grant_authority ON worker_position_permissions;
CREATE TRIGGER trg_check_permission_grant_authority
BEFORE INSERT OR UPDATE OF is_active, position_id, permission_id, granted_by_user_id ON worker_position_permissions
FOR EACH ROW EXECUTE FUNCTION fn_check_permission_grant_authority();

DROP TRIGGER IF EXISTS trg_grant_default_position_permissions ON worker_institution_positions;
CREATE TRIGGER trg_grant_default_position_permissions AFTER INSERT ON worker_institution_positions
FOR EACH ROW EXECUTE FUNCTION fn_trg_grant_default_position_permissions();

DROP TRIGGER IF EXISTS trg_regrant_default_position_permissions ON worker_institution_positions;
CREATE TRIGGER trg_regrant_default_position_permissions
AFTER UPDATE OF position_type ON worker_institution_positions
FOR EACH ROW WHEN (NEW.is_active AND OLD.position_type IS DISTINCT FROM NEW.position_type)
EXECUTE FUNCTION fn_trg_grant_default_position_permissions();

DROP TRIGGER IF EXISTS trg_revoke_permissions_on_position_end ON worker_institution_positions;
CREATE TRIGGER trg_revoke_permissions_on_position_end AFTER UPDATE OF is_active ON worker_institution_positions
FOR EACH ROW WHEN (OLD.is_active AND NOT NEW.is_active) EXECUTE FUNCTION fn_revoke_permissions_on_position_end();

DROP TRIGGER IF EXISTS trg_license_permission_sync ON institution_licenses;
CREATE TRIGGER trg_license_permission_sync
AFTER INSERT OR UPDATE OF license_status, valid_from, valid_until ON institution_licenses
FOR EACH ROW EXECUTE FUNCTION fn_trg_license_permission_sync();

-- ─── BAŞVURU DOĞRULAMA ───
DROP TRIGGER IF EXISTS trg_check_ifa_applicant_verified ON institution_formation_applications;
CREATE TRIGGER trg_check_ifa_applicant_verified BEFORE INSERT ON institution_formation_applications
FOR EACH ROW EXECUTE FUNCTION fn_check_applicant_is_verified();

DROP TRIGGER IF EXISTS trg_check_branch_application_authority ON institution_branch_applications;
CREATE TRIGGER trg_check_branch_application_authority BEFORE INSERT ON institution_branch_applications
FOR EACH ROW EXECUTE FUNCTION fn_check_branch_application_authority();

-- ─── EĞİTİM + LOJİSTİK ───
DROP TRIGGER IF EXISTS trg_sync_enrollment_count ON education_enrollments;
CREATE TRIGGER trg_sync_enrollment_count AFTER INSERT OR DELETE OR UPDATE OF enrollment_status, listing_id
ON education_enrollments FOR EACH ROW EXECUTE FUNCTION fn_sync_enrollment_count();

DROP TRIGGER IF EXISTS trg_check_shipment_sla ON logistics_status_events;
CREATE TRIGGER trg_check_shipment_sla AFTER INSERT ON logistics_status_events
FOR EACH ROW EXECUTE FUNCTION fn_check_shipment_sla();

-- ─── SYNC TRIGGER BAĞLAMA ───
CALL sp_attach_sync_triggers();

COMMIT;