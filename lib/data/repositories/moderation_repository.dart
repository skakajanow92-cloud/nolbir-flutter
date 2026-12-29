import '../../core/network/api_client.dart';
import '../../models/moderation/pending_verification.dart';

/// Moderatör paneli için backend endpoint'leri.
/// `system_routes.js`'teki `/api/v1/system/verification/*` yollarını çağırır.
class ModerationRepository {
  final ApiClient _client;
  ModerationRepository({ApiClient? client}) : _client = client ?? ApiClient.main;

  /// Bekleyen B1/B2/C1 başvurularını listeler.
  /// GET /api/v1/system/verification/pending
  Future<List<PendingVerification>> fetchPendingVerifications() async {
    final response = await _client.get<Map<String, dynamic>>(
      '/api/v1/system/verification/pending',
    );
    final data = response.data!;
    final items = (data['items'] as List?) ?? const [];
    return items
        .whereType<Map>()
        .map((m) => PendingVerification.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  /// Başvuruyu onaylar.
  /// POST /api/v1/system/verification/approve
  Future<void> approveVerification({
    required String approvalId,
    String? reviewerNotes,
    String? validUntil,
    String? sessionId,
  }) async {
    await _client.post(
      '/api/v1/system/verification/approve',
      data: {
        'approval_id': approvalId,
        if (reviewerNotes != null && reviewerNotes.isNotEmpty)
          'reviewer_notes': reviewerNotes,
        'valid_until': ?validUntil,
        'session_id': ?sessionId,
      },
    );
  }

  /// Başvuruyu reddeder.
  /// POST /api/v1/system/verification/reject
  Future<void> rejectVerification({
    required String approvalId,
    required String rejectionReason,
  }) async {
    await _client.post(
      '/api/v1/system/verification/reject',
      data: {
        'approval_id': approvalId,
        'rejection_reason': rejectionReason,
      },
    );
  }

  /// Belge için presigned URL döner (1 saat geçerli).
  /// GET /api/v1/system/verification/document/:documentId/url
  Future<DocumentUrlInfo> getDocumentUrl(String documentId) async {
    final response = await _client.get<Map<String, dynamic>>(
      '/api/v1/system/verification/document/$documentId/url',
    );
    return DocumentUrlInfo.fromJson(response.data!);
  }

  /// C1 görüşmesi planlar.
  /// POST /api/v1/system/verification/sessions
  Future<C1Session> createSession({
    required int targetUserId,
    required int verificationMethod,   // 0=IN_PERSON, 1=LIVE_CALL
    String? branchId,
    String? scheduledAt,
    String? workerNotes,
  }) async {
    final response = await _client.post<Map<String, dynamic>>(
      '/api/v1/system/verification/sessions',
      data: {
        'target_user_id': targetUserId,
        'verification_method': verificationMethod,
        'branch_id': ?branchId,
        'scheduled_at': ?scheduledAt,
        'worker_notes': ?workerNotes,
      },
    );
    final session = Map<String, dynamic>.from(
      (response.data!['session'] as Map?) ?? const {},
    );
    return C1Session.fromJson(session);
  }

  /// C1 görüşmesini tamamlar.
  /// POST /api/v1/system/verification/sessions/:sessionId/complete
  Future<void> completeSession({
    required String sessionId,
    String? conductedAt,
    String? recordingMediaId,
    String? workerNotes,
  }) async {
    await _client.post(
      '/api/v1/system/verification/sessions/$sessionId/complete',
      data: {
        'conducted_at': ?conductedAt,
        'recording_media_id': ?recordingMediaId,
        'worker_notes': ?workerNotes,
      },
    );
  }

  /// C1 görüşmelerini listeler.
  /// GET /api/v1/system/verification/sessions
  Future<List<C1Session>> fetchSessions({
    int? status,
    int? targetUserId,
    int limit = 100,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      '/api/v1/system/verification/sessions',
      query: {
        'status': ?status,
        'target_user_id': ?targetUserId,
        'limit': limit,
      },
    );
    final data = response.data!;
    final items = (data['items'] as List?) ?? const [];
    return items
        .whereType<Map>()
        .map((m) => C1Session.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }
}