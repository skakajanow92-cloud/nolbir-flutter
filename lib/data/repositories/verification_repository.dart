import 'dart:typed_data';

import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../models/form_card/verification_level.dart';

/// Bir adımın güncel durumu.
enum StepStatus { locked, available, pending, approved, rejected }

/// C1 adımında kullanıcının seçebileceği başvuru türü.
/// NOT: Backend C1 için sadece `note` alanı alıyor; bu enum UI'da
/// kullanıcıya seçim sunmak için, `note` içine yazılarak gönderilir.
enum FullAccessRequestType { branchVisit, liveInterview }

extension FullAccessRequestTypeX on FullAccessRequestType {
  String get label => switch (this) {
    FullAccessRequestType.branchVisit => "Şubeye Başvuru",
    FullAccessRequestType.liveInterview => "Canlı Görüşme Talebi",
  };
}

/// Backend'in `documents` dizisindeki tek bir belge kaydı (B1/B2).
///
/// Backend enum label string döner:
///   document_type: "PASSPORT" | "NATIONAL_ID" | "RESIDENCE_PERMIT" | "CITIZENSHIP_CERTIFICATE"
///   verification_status: "PENDING" | "VERIFIED" | "REJECTED"
class VerificationDocument {
  final String id;
  final String documentType;
  final String documentNumber;
  final String verificationStatus;
  final String? rejectionReason;
  final DateTime? validFrom;
  final DateTime? validUntil;
  final DateTime? reviewedAt;

  const VerificationDocument({
    required this.id,
    required this.documentType,
    required this.documentNumber,
    required this.verificationStatus,
    this.rejectionReason,
    this.validFrom,
    this.validUntil,
    this.reviewedAt,
  });
}

/// Kullanıcının doğrulama akışındaki TEK gerçek kaynak.
///
/// Backend'in `/auth/verification/me` cevabına göre şekillenir:
/// - `approvedLevel`: `active_levels` içindeki en yüksek seviye
/// - `pendingLevel`: `pending_approvals` içindeki `requested_level`
/// - `documents`: belge geçmişi (B1/B2)
///
/// A1 (emailVerified) artık kullanıcı aksiyonu gerektirmiyor — register
/// içinde otomatik açılıyor. `approvedLevel` en az `emailVerified` olur.
class VerificationStatus {
  final VerificationLevel approvedLevel;
  final VerificationLevel? pendingLevel;
  final String? rejectionReason;
  final String? pendingApprovalId;
  final String? pendingApprovalType;
  final List<VerificationDocument> documents;

  const VerificationStatus({
    this.approvedLevel = VerificationLevel.none,
    this.pendingLevel,
    this.rejectionReason,
    this.pendingApprovalId,
    this.pendingApprovalType,
    this.documents = const [],
  });

  /// Kullanıcıya gösterilecek adımlar — A1 (email) çıkarıldı çünkü
  /// register'da otomatik açılıyor. Sadece A2/B1/B2/C1 gösterilir.
  static const steps = [
    VerificationLevel.phoneVerified,
    VerificationLevel.nationalDocumentVerified,
    VerificationLevel.internationalDocumentVerified,
    VerificationLevel.fullAccess,
  ];

  StepStatus statusFor(VerificationLevel level) {
    if (level.index <= approvedLevel.index) return StepStatus.approved;
    if (pendingLevel == level) return StepStatus.pending;
    final previousApproved = level.index - 1 <= approvedLevel.index;
    if (!previousApproved) return StepStatus.locked;
    if (rejectionReason != null && pendingLevel == null) {
      return StepStatus.rejected;
    }
    return StepStatus.available;
  }

  VerificationStatus copyWith({
    VerificationLevel? approvedLevel,
    VerificationLevel? pendingLevel,
    bool clearPending = false,
    String? rejectionReason,
    bool clearRejection = false,
    String? pendingApprovalId,
    String? pendingApprovalType,
    List<VerificationDocument>? documents,
  }) {
    return VerificationStatus(
      approvedLevel: approvedLevel ?? this.approvedLevel,
      pendingLevel: clearPending ? null : (pendingLevel ?? this.pendingLevel),
      rejectionReason: clearRejection
          ? null
          : (rejectionReason ?? this.rejectionReason),
      pendingApprovalId: clearPending
          ? null
          : (pendingApprovalId ?? this.pendingApprovalId),
      pendingApprovalType: clearPending
          ? null
          : (pendingApprovalType ?? this.pendingApprovalType),
      documents: documents ?? this.documents,
    );
  }
}

/// B1/B2 multipart yükleme için parametre paketi.
class DocumentUploadPayload {
  final Uint8List bytes;
  final String fileName;
  final String mimeType;
  final int documentType; // 0=PASSPORT, 2=RESIDENCE_PERMIT
  final int countryCode;
  final String documentNumber;
  final DateTime? validFrom;
  final DateTime? validUntil;

  const DocumentUploadPayload({
    required this.bytes,
    required this.fileName,
    required this.mimeType,
    required this.documentType,
    required this.countryCode,
    required this.documentNumber,
    this.validFrom,
    this.validUntil,
  });
}

/// Kimlik doğrulama akışının veri kaynağı sözleşmesi.
///
/// A1 (email) artık yok — register otomatik açıyor. Sadece A2/B1/B2/C1 var.
abstract class VerificationRepository {
  Future<VerificationStatus> fetchStatus();

  // A2: telefon + SMS kodu
  Future<void> sendPhoneCode();
  Future<VerificationStatus> confirmPhoneCode({required String code});

  // B1: yerli evrak (multipart)
  Future<VerificationStatus> submitNationalDocument(
    DocumentUploadPayload payload,
  );

  // B2: uluslararası belge (multipart)
  Future<VerificationStatus> submitInternationalDocument(
    DocumentUploadPayload payload,
  );

  // C1: tam yetki başvurusu (JSON, sadece note)
  Future<VerificationStatus> submitFullAccessRequest({
    required FullAccessRequestType type,
    String? note,
  });
}

/// Geliştirme/mock implementasyonu.
class MockVerificationRepository implements VerificationRepository {
  VerificationStatus _status = const VerificationStatus();

  @override
  Future<VerificationStatus> fetchStatus() async {
    await Future.delayed(const Duration(milliseconds: 250));
    return _status;
  }

  @override
  Future<void> sendPhoneCode() async {
    await Future.delayed(const Duration(milliseconds: 300));
  }

  @override
  Future<VerificationStatus> confirmPhoneCode({required String code}) async {
    await Future.delayed(const Duration(milliseconds: 300));
    _requireSixDigitCode(code);
    _status = _status.copyWith(
      approvedLevel: VerificationLevel.phoneVerified,
      clearPending: true,
      clearRejection: true,
    );
    return _status;
  }

  @override
  Future<VerificationStatus> submitNationalDocument(
    DocumentUploadPayload payload,
  ) async {
    await Future.delayed(const Duration(milliseconds: 400));
    _status = _status.copyWith(
      pendingLevel: VerificationLevel.nationalDocumentVerified,
      clearRejection: true,
      pendingApprovalId: "mock_approval_b1",
      pendingApprovalType: "B1",
    );
    Future.delayed(const Duration(seconds: 3), () {
      if (_status.pendingLevel == VerificationLevel.nationalDocumentVerified) {
        _status = _status.copyWith(
          approvedLevel: VerificationLevel.nationalDocumentVerified,
          clearPending: true,
        );
      }
    });
    return _status;
  }

  @override
  Future<VerificationStatus> submitInternationalDocument(
    DocumentUploadPayload payload,
  ) async {
    await Future.delayed(const Duration(milliseconds: 400));
    _status = _status.copyWith(
      pendingLevel: VerificationLevel.internationalDocumentVerified,
      clearRejection: true,
      pendingApprovalId: "mock_approval_b2",
      pendingApprovalType: "B2",
    );
    Future.delayed(const Duration(seconds: 3), () {
      if (_status.pendingLevel ==
          VerificationLevel.internationalDocumentVerified) {
        _status = _status.copyWith(
          approvedLevel: VerificationLevel.internationalDocumentVerified,
          clearPending: true,
        );
      }
    });
    return _status;
  }

  @override
  Future<VerificationStatus> submitFullAccessRequest({
    required FullAccessRequestType type,
    String? note,
  }) async {
    await Future.delayed(const Duration(milliseconds: 400));
    _status = _status.copyWith(
      approvedLevel: VerificationLevel.fullAccess,
      clearPending: true,
      clearRejection: true,
    );
    return _status;
  }

  void _requireSixDigitCode(String code) {
    if (code.length != 6 || !RegExp(r'^\d+$').hasMatch(code)) {
      throw const ApiException("Kod 6 haneli olmalı");
    }
  }
}

/// Gerçek backend'e bağlı implementasyon.
class DioVerificationRepository implements VerificationRepository {
  final ApiClient _client;

  DioVerificationRepository({ApiClient? client})
    : _client = client ?? ApiClient.main;

  VerificationLevel _levelFromInt(int? level) {
    if (level == null) return VerificationLevel.none;
    return switch (level) {
      0 => VerificationLevel.emailVerified,
      1 => VerificationLevel.phoneVerified,
      2 => VerificationLevel.nationalDocumentVerified,
      3 => VerificationLevel.internationalDocumentVerified,
      4 => VerificationLevel.fullAccess,
      _ => VerificationLevel.none,
    };
  }

  static const _base = "/api/v1/auth";

  VerificationStatus _fromJson(Map<String, dynamic> json) {
    final activeLevels = (json['active_levels'] as List?) ?? const [];
    final pendingApprovals = (json['pending_approvals'] as List?) ?? const [];
    final documentsJson = (json['documents'] as List?) ?? const [];

    int maxLevel = -1;
    for (final a in activeLevels) {
      final lv = (a['level'] as num?)?.toInt() ?? -1;
      if (lv > maxLevel) maxLevel = lv;
    }

    int? pendingLevelInt;
    String? pendingApprovalId;
    String? pendingApprovalType;
    if (pendingApprovals.isNotEmpty) {
      final p = pendingApprovals.first as Map<String, dynamic>;
      pendingLevelInt = (p['requested_level'] as num?)?.toInt();
      pendingApprovalId = p['approval_id'] as String?;
      pendingApprovalType = p['type'] as String?;
    }

    return VerificationStatus(
      approvedLevel: _levelFromInt(maxLevel >= 0 ? maxLevel : null),
      pendingLevel: pendingLevelInt != null
          ? _levelFromInt(pendingLevelInt)
          : null,
      pendingApprovalId: pendingApprovalId,
      pendingApprovalType: pendingApprovalType,
      documents: documentsJson.map((d) {
        final m = d as Map<String, dynamic>;
        return VerificationDocument(
          id: m['id'] as String,
          documentType: (m['document_type'] as String?) ?? 'PASSPORT',
          documentNumber: (m['document_number'] as String?) ?? '',
          verificationStatus:
              (m['verification_status'] as String?) ?? 'PENDING',
          rejectionReason: m['rejection_reason'] as String?,
          validFrom: m['valid_from'] != null
              ? DateTime.tryParse(m['valid_from'] as String)
              : null,
          validUntil: m['valid_until'] != null
              ? DateTime.tryParse(m['valid_until'] as String)
              : null,
          reviewedAt: m['reviewed_at'] != null
              ? DateTime.tryParse(m['reviewed_at'] as String)
              : null,
        );
      }).toList(),
    );
  }

  @override
  Future<VerificationStatus> fetchStatus() async {
    final response = await _client.get<Map<String, dynamic>>(
      "$_base/verification/me",
    );
    return _fromJson(response.data!);
  }

  @override
  Future<void> sendPhoneCode() async {
    // Backend phoneNumber almıyor; kullanıcının kayıtlı telefonu kullanılır.
    await _client.post("$_base/phone/request");
  }

  @override
  Future<VerificationStatus> confirmPhoneCode({required String code}) async {
    await _client.post<Map<String, dynamic>>(
      "/auth/phone/verify",
      data: {"code": code},
    );
    return fetchStatus();
  }

  Future<VerificationStatus> _submitDocumentMultipart(
    String endpoint,
    DocumentUploadPayload payload,
  ) async {
    final fields = <String, String>{
      'document_type': '${payload.documentType}',
      'country_code': '${payload.countryCode}',
      'document_number': payload.documentNumber,
      if (payload.validFrom != null)
        'valid_from':
            '${payload.validFrom!.year.toString().padLeft(4, '0')}-'
            '${payload.validFrom!.month.toString().padLeft(2, '0')}-'
            '${payload.validFrom!.day.toString().padLeft(2, '0')}',
      if (payload.validUntil != null)
        'valid_until':
            '${payload.validUntil!.year.toString().padLeft(4, '0')}-'
            '${payload.validUntil!.month.toString().padLeft(2, '0')}-'
            '${payload.validUntil!.day.toString().padLeft(2, '0')}',
    };

    await _client.uploadFile(
      endpoint,
      bytes: Uint8List.fromList(payload.bytes),
      fileName: payload.fileName,
      fieldName: 'id_document',
      extraFields: fields,
    );

    return fetchStatus();
  }

  @override
  Future<VerificationStatus> submitNationalDocument(
    DocumentUploadPayload payload,
  ) {
    return _submitDocumentMultipart('$_base/verification/b1', payload);
  }

  @override
  Future<VerificationStatus> submitInternationalDocument(
    DocumentUploadPayload payload,
  ) {
    return _submitDocumentMultipart('$_base/verification/b2', payload);
  }

  @override
  Future<VerificationStatus> submitFullAccessRequest({
    required FullAccessRequestType type,
    String? note,
  }) async {
    final combinedNote = [
      type.label,
      if (note != null && note.trim().isNotEmpty) note.trim(),
    ].join(' · ');

    await _client.post<Map<String, dynamic>>(
      "$_base/verification/c1",
      data: {"note": combinedNote},
    );
    return fetchStatus();
  }
}
