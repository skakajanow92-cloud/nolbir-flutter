import 'dart:typed_data';

import '../../core/network/api_client.dart';
import '../../core/utils/formatters.dart';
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
/// - `approvedLevels`: `active_levels` içindeki tüm seviyeler (Set)
/// - `pendingLevel`: `pending_approvals` içindeki `requested_level`
/// - `documents`: belge geçmişi (B1/B2)
///
/// SEVİYE HİYERARŞİSİ:
/// - A1 (emailVerified) — register'da otomatik
/// - A2 (phoneVerified) — A1 sonrası
/// - B1 (nationalDocumentVerified) — A2 sonrası; temel seviye
/// - B2 (internationalDocumentVerified) — B1 sonrası; **C1'den bağımsız**
/// - C1 (fullAccess) — B1 sonrası; **B2'den bağımsız**
///
/// B2 ve C1 birbirini gerektirmez. B1 açıksa ikisi de başvuruya açıktır.
class VerificationStatus {
  /// Onaylı tüm seviyeler (Set). Kümülatif değil — her seviye bağımsız.
  final Set<VerificationLevel> approvedLevels;
  final VerificationLevel? pendingLevel;
  final String? rejectionReason;
  final String? pendingApprovalId;
  final String? pendingApprovalType;
  final List<VerificationDocument> documents;

  const VerificationStatus({
    this.approvedLevels = const {},
    this.pendingLevel,
    this.rejectionReason,
    this.pendingApprovalId,
    this.pendingApprovalType,
    this.documents = const [],
  });

  /// En yüksek onaylı seviye — geriye uyumluluk için (ör. "mevcut seviye"
  /// gösterimi, kümülatif yetenek getter'ları). `approvedLevels` boşsa
  /// `VerificationLevel.none` döner.
  VerificationLevel get approvedLevel {
    if (approvedLevels.isEmpty) return VerificationLevel.none;
    return approvedLevels.reduce((a, b) => a.index >= b.index ? a : b);
  }

  /// Kullanıcıya gösterilecek adımlar — A1 (email) çıkarıldı çünkü
  /// register'da otomatik açılıyor. Sadece A2/B1/B2/C1 gösterilir.
  static const steps = [
    VerificationLevel.phoneVerified,
    VerificationLevel.nationalDocumentVerified,
    VerificationLevel.internationalDocumentVerified,
    VerificationLevel.fullAccess,
  ];

  /// Bir seviyenin güncel durumu.
  StepStatus statusFor(VerificationLevel level) {
    // 1) Bu seviye onaylı mı?
    if (approvedLevels.contains(level)) return StepStatus.approved;
    // 2) Bu seviye için bekleyen başvuru var mı?
    if (pendingLevel == level) return StepStatus.pending;
    // 3) Ön koşul sağlanmış mı?
    if (!_prerequisitesMet(level)) return StepStatus.locked;
    // 4) Reddedilmiş mi?
    if (rejectionReason != null && pendingLevel == null) {
      return StepStatus.rejected;
    }
    return StepStatus.available;
  }

  /// Seviye için ön koşullar:
  /// - A2 (phoneVerified): A1 (emailVerified) — register'da otomatik
  /// - B1 (nationalDocumentVerified): A2
  /// - B2 (internationalDocumentVerified): B1 (C1 değil)
  /// - C1 (fullAccess): B1 (B2 değil)
  bool _prerequisitesMet(VerificationLevel level) {
    switch (level) {
      case VerificationLevel.none:
        return true;
      case VerificationLevel.emailVerified:
        return true;
      case VerificationLevel.phoneVerified:
        return approvedLevels.contains(VerificationLevel.emailVerified);
      case VerificationLevel.nationalDocumentVerified:
        return approvedLevels.contains(VerificationLevel.phoneVerified);
      case VerificationLevel.internationalDocumentVerified:
        // B2 için tek ön koşul B1 — C1 gerekmez
        return approvedLevels.contains(
          VerificationLevel.nationalDocumentVerified,
        );
      case VerificationLevel.fullAccess:
        // C1 için tek ön koşul B1 — B2 gerekmez
        return approvedLevels.contains(
          VerificationLevel.nationalDocumentVerified,
        );
    }
  }

  VerificationStatus copyWith({
    Set<VerificationLevel>? approvedLevels,
    VerificationLevel? pendingLevel,
    bool clearPending = false,
    String? rejectionReason,
    bool clearRejection = false,
    String? pendingApprovalId,
    String? pendingApprovalType,
    List<VerificationDocument>? documents,
  }) {
    return VerificationStatus(
      approvedLevels: approvedLevels ?? this.approvedLevels,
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
  final DateTime? birthDate;
  final int? nationalityCountryCode;

  const DocumentUploadPayload({
    required this.bytes,
    required this.fileName,
    required this.mimeType,
    required this.documentType,
    required this.countryCode,
    required this.documentNumber,
    this.validFrom,
    this.validUntil,
    this.birthDate,
    this.nationalityCountryCode,
  });
}

/// Kimlik doğrulama akışının veri kaynağı sözleşmesi.
///
/// A1 (email) artık yok — register otomatik açıyor. Sadece A2/B1/B2/C1 var.
abstract class VerificationRepository {
  Future<VerificationStatus> fetchStatus();

  // A2: telefon + SMS kodu
  Future<void> sendPhoneCode({required String phoneNo});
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

    // Tüm aktif seviyeleri Set'e ekle (kümülatif değil — her seviye bağımsız)
    final approvedLevels = <VerificationLevel>{};
    for (final a in activeLevels) {
      final lv = (a['level'] as num?)?.toInt();
      if (lv != null) {
        approvedLevels.add(_levelFromInt(lv));
      }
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
      approvedLevels: approvedLevels,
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
  Future<void> sendPhoneCode({required String phoneNo}) async {
    await _client.post('$_base/phone/request', data: {'phone_no': phoneNo});
  }

  @override
  Future<VerificationStatus> confirmPhoneCode({required String code}) async {
    await _client.post<Map<String, dynamic>>(
      "$_base/phone/verify",
      data: {"code": code},
    );
    return fetchStatus();
  }

  Future<VerificationStatus> _submitDocumentMultipart(
    String endpoint,
    DocumentUploadPayload p,
  ) async {
    final fields = <String, String>{
      'document_type': '${p.documentType}',
      'country_code': '${p.countryCode}',
      'document_number': p.documentNumber,
      if (p.validFrom != null) 'valid_from': formatDate(p.validFrom!),
      if (p.validUntil != null) 'valid_until': formatDate(p.validUntil!),
      if (p.birthDate != null) 'birth_date': formatDate(p.birthDate!),
      if (p.nationalityCountryCode != null)
        'nationality_country_code': p.nationalityCountryCode.toString(),
    };

    await _client.uploadFile(
      endpoint,
      bytes: Uint8List.fromList(p.bytes),
      fileName: p.fileName,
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
