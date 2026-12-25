/// `GET /api/v1/system/verification/pending` cevabındaki tek başvuru.
class PendingVerification {
  final String approvalId;
  final String type;          // "B1" | "B2" | "C1"
  final int approvalType;     // 11 | 12 | 13
  final int? requestedLevel;  // 2 | 3 | 4
  final TargetUser targetUser;
  final DocumentInfo? document;
  final SessionInfo? session;
  final String requestedAt;
  final String? expiresAt;

  const PendingVerification({
    required this.approvalId,
    required this.type,
    required this.approvalType,
    this.requestedLevel,
    required this.targetUser,
    this.document,
    this.session,
    required this.requestedAt,
    this.expiresAt,
  });

  factory PendingVerification.fromJson(Map<String, dynamic> j) =>
      PendingVerification(
        approvalId: (j['approval_id'] ?? '').toString(),
        type: (j['type'] ?? 'UNKNOWN').toString(),
        approvalType: (j['approval_type'] as num?)?.toInt() ?? 0,
        requestedLevel: (j['requested_level'] as num?)?.toInt(),
        targetUser: TargetUser.fromJson(
          Map<String, dynamic>.from((j['target_user'] as Map?) ?? const {}),
        ),
        document: j['document'] is Map
            ? DocumentInfo.fromJson(
                Map<String, dynamic>.from(j['document'] as Map),
              )
            : null,
        session: j['session'] is Map
            ? SessionInfo.fromJson(
                Map<String, dynamic>.from(j['session'] as Map),
              )
            : null,
        requestedAt: (j['requested_at'] ?? '').toString(),
        expiresAt: j['expires_at'] as String?,
      );
}

class TargetUser {
  final int id;
  final String email;
  final String? fullName;
  final String? phoneNo;

  const TargetUser({
    required this.id,
    required this.email,
    this.fullName,
    this.phoneNo,
  });

  factory TargetUser.fromJson(Map<String, dynamic> j) => TargetUser(
        id: (j['id'] as num?)?.toInt() ?? 0,
        email: (j['email'] ?? '').toString(),
        fullName: j['full_name'] as String?,
        phoneNo: j['phone_no'] as String?,
      );
}

class DocumentInfo {
  final String id;
  final int documentType;       // 0=PASSPORT, 2=RESIDENCE_PERMIT
  final String? documentNumber;
  final int countryCode;
  final String? validFrom;
  final String? validUntil;
  final int verificationStatus;

  const DocumentInfo({
    required this.id,
    required this.documentType,
    this.documentNumber,
    required this.countryCode,
    this.validFrom,
    this.validUntil,
    required this.verificationStatus,
  });

  factory DocumentInfo.fromJson(Map<String, dynamic> j) => DocumentInfo(
        id: (j['id'] ?? '').toString(),
        documentType: (j['document_type'] as num?)?.toInt() ?? 0,
        documentNumber: j['document_number'] as String?,
        countryCode: (j['country_code'] as num?)?.toInt() ?? 0,
        validFrom: j['valid_from'] as String?,
        validUntil: j['valid_until'] as String?,
        verificationStatus: (j['verification_status'] as num?)?.toInt() ?? 0,
      );
}

class SessionInfo {
  final String id;
  final int method;        // 0=IN_PERSON, 1=LIVE_CALL
  final int status;        // 0=PLANNED, 1=COMPLETED, ...
  final String? scheduledAt;
  final String? conductedAt;
  final String? recordingMediaId;

  const SessionInfo({
    required this.id,
    required this.method,
    required this.status,
    this.scheduledAt,
    this.conductedAt,
    this.recordingMediaId,
  });

  factory SessionInfo.fromJson(Map<String, dynamic> j) => SessionInfo(
        id: (j['id'] ?? '').toString(),
        method: (j['method'] as num?)?.toInt() ?? 0,
        status: (j['status'] as num?)?.toInt() ?? 0,
        scheduledAt: j['scheduled_at'] as String?,
        conductedAt: j['conducted_at'] as String?,
        recordingMediaId: j['recording_media_id'] as String?,
      );
}

/// `GET /api/v1/system/verification/document/:id/url` cevabı.
class DocumentUrlInfo {
  final String url;
  final String contentType;
  final int sizeBytes;
  final int expiresIn;

  const DocumentUrlInfo({
    required this.url,
    required this.contentType,
    required this.sizeBytes,
    required this.expiresIn,
  });

  factory DocumentUrlInfo.fromJson(Map<String, dynamic> j) => DocumentUrlInfo(
        url: (j['url'] ?? '').toString(),
        contentType: (j['content_type'] ?? 'application/pdf').toString(),
        sizeBytes: (j['size_bytes'] as num?)?.toInt() ?? 0,
        expiresIn: (j['expires_in'] as num?)?.toInt() ?? 3600,
      );
}

/// C1 görüşme kaydı.
class C1Session {
  final String id;
  final int targetUserId;
  final int conductedByUserId;
  final String? branchId;
  final int verificationMethod;
  final int targetVerificationTier;
  final String? scheduledAt;
  final String? conductedAt;
  final String? recordingMediaId;
  final int sessionStatus;
  final String? workerNotes;

  const C1Session({
    required this.id,
    required this.targetUserId,
    required this.conductedByUserId,
    this.branchId,
    required this.verificationMethod,
    required this.targetVerificationTier,
    this.scheduledAt,
    this.conductedAt,
    this.recordingMediaId,
    required this.sessionStatus,
    this.workerNotes,
  });

  factory C1Session.fromJson(Map<String, dynamic> j) => C1Session(
        id: (j['id'] ?? '').toString(),
        targetUserId: (j['target_user_id'] as num?)?.toInt() ?? 0,
        conductedByUserId: (j['conducted_by_user_id'] as num?)?.toInt() ?? 0,
        branchId: j['branch_id'] as String?,
        verificationMethod: (j['verification_method'] as num?)?.toInt() ?? 0,
        targetVerificationTier:
            (j['target_verification_tier'] as num?)?.toInt() ?? 4,
        scheduledAt: j['scheduled_at'] as String?,
        conductedAt: j['conducted_at'] as String?,
        recordingMediaId: j['recording_media_id'] as String?,
        sessionStatus: (j['session_status'] as num?)?.toInt() ?? 0,
        workerNotes: j['worker_notes'] as String?,
      );
}