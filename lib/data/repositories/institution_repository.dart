import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../core/network/api_client.dart';

/// Kurum oluşturma, ortaklık ve çalışma başvuruları için backend bağlantısı.
/// Backend endpoint'leri: `/api/v1/institutions/*`.
class InstitutionRepository {
  final ApiClient _client;
  InstitutionRepository({ApiClient? client})
    : _client = client ?? ApiClient.main;

  static const _base = '/api/v1/institutions';

  // ============================================================
  // KURUM OLUŞTURMA
  // ============================================================

  /// Kurum oluşturma başvurusu — multipart upload.
  /// Backend: POST /api/v1/institutions/applications
  Future<InstitutionFormationResult> submitFormationApplication({
    required String institutionName,
    required String taxNumber,
    String? taxOffice,
    required int countryCode,
    String? registrationNumber,
    int legalForm = 0,
    double boardApprovalThreshold = 0.5,
    required String officeAddress,
    double? officeLat,
    double? officeLng,
    required Uint8List incorporationContractBytes,
    required String incorporationContractFileName,
    required Uint8List tradeRegistryGazetteBytes,
    required String tradeRegistryGazetteFileName,
    int? currencyCode,
    required List<int> licenses,
    required List<Map<String, dynamic>> partners,
    List<Map<String, dynamic>> bankAccounts = const [],
    List<Map<String, dynamic>> fixedAssets = const [],
    required List<int> walletCurrencies,
    List<Map<String, dynamic>> partnerBanks = const [],
  }) async {
    final fields = <String, String>{
      'institution_name': institutionName,
      'tax_number': taxNumber,
      if (taxOffice != null && taxOffice.isNotEmpty) 'tax_office': taxOffice,
      'country_code': '$countryCode',
      if (registrationNumber != null && registrationNumber.isNotEmpty)
        'registration_number': registrationNumber,
      'legal_form': '$legalForm',
      'board_approval_threshold': '$boardApprovalThreshold',
      'office_address': officeAddress,
      if (officeLat != null) 'office_latitude': '$officeLat',
      if (officeLng != null) 'office_longitude': '$officeLng',
      if (currencyCode != null) 'currency_code': '$currencyCode',
      'licenses': jsonEncode(licenses),
      'partners': jsonEncode(partners),
      'bank_accounts': jsonEncode(bankAccounts),
      'fixed_assets': jsonEncode(fixedAssets),
      'wallet_currencies': jsonEncode(walletCurrencies),
      'partner_banks': jsonEncode(partnerBanks),
    };

    final formData = FormData();
    for (final e in fields.entries) {
      formData.fields.add(MapEntry(e.key, e.value));
    }
    formData.files.add(
      MapEntry(
        'incorporation_contract',
        MultipartFile.fromBytes(
          incorporationContractBytes,
          filename: incorporationContractFileName,
        ),
      ),
    );
    formData.files.add(
      MapEntry(
        'trade_registry_gazette',
        MultipartFile.fromBytes(
          tradeRegistryGazetteBytes,
          filename: tradeRegistryGazetteFileName,
        ),
      ),
    );

    final response = await _client.post<Map<String, dynamic>>(
      '$_base/applications',
      data: formData,
    );
    return InstitutionFormationResult.fromJson(response.data!);
  }

  /// Kullanıcının kendi kurum başvuruları.
  /// Backend: GET /api/v1/institutions/applications/mine
  Future<List<InstitutionFormationApplication>> listMyFormationApplications({
    int? limit,
    String? cursor,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/applications/mine',
      query: {
        if (limit != null) 'limit': limit,
        if (cursor != null) 'cursor': cursor,
      },
    );
    final items = (response.data!['items'] as List?) ?? const [];
    return items
        .whereType<Map>()
        .map(
          (m) => InstitutionFormationApplication.fromJson(
            Map<String, dynamic>.from(m),
          ),
        )
        .toList();
  }

  // ============================================================
  // ORTAKLIK BAŞVURUSU
  // ============================================================

  /// Ortaklık başvurusu.
  /// Backend: POST /api/v1/institutions/:id/partner-applications
  Future<Map<String, dynamic>> submitPartnerApplication({
    required int institutionId,
    required int applicationKind, // 0 = yeni ortak, 1 = sermaye artırımı
    int? positionType, // 2=EQUITY_PARTNER, 3=MANAGING_PARTNER
    required int currencyCode,
    required double companyValue,
    required List<Map<String, dynamic>> contributions,
    String? motivation,
    int validDays = 30,
  }) async {
    final response = await _client.post<Map<String, dynamic>>(
      '$_base/$institutionId/partner-applications',
      data: {
        'application_kind': applicationKind,
        if (positionType != null) 'position_type': positionType,
        'currency_code': currencyCode,
        'company_value': companyValue,
        'contributions': contributions,
        if (motivation != null && motivation.trim().isNotEmpty)
          'motivation': motivation.trim(),
        'valid_days': validDays,
      },
    );
    return response.data!;
  }

  // ============================================================
  // ÇALIŞMA BAŞVURUSU
  // ============================================================

  /// Çalışma başvurusu.
  /// Backend: POST /api/v1/institutions/:id/employment-applications
  Future<Map<String, dynamic>> submitEmploymentApplication({
    required int institutionId,
    required int positionType, // 0=SALARIED_EMPLOYEE, 1=COMMISSION_WORKER
    double? proposedMonthlySalary,
    double? proposedCommissionRate,
    int? currencyCode,
    String? coverNote,
  }) async {
    final response = await _client.post<Map<String, dynamic>>(
      '$_base/$institutionId/employment-applications',
      data: {
        'position_type': positionType,
        if (proposedMonthlySalary != null)
          'proposed_monthly_salary': proposedMonthlySalary,
        if (proposedCommissionRate != null)
          'proposed_commission_rate': proposedCommissionRate,
        if (currencyCode != null) 'currency_code': currencyCode,
        if (coverNote != null && coverNote.trim().isNotEmpty)
          'cover_note': coverNote.trim(),
      },
    );
    return response.data!;
  }

  // ============================================================
  // KURUM PROFİLİ / ARAMA
  // ============================================================

  /// Kurum arama.
  /// Backend: GET /api/v1/institutions/search?q=...&country_code=...
  Future<List<InstitutionSummary>> searchInstitutions({
    required String q,
    int? countryCode,
    int limit = 20,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/search',
      query: {
        'q': q,
        if (countryCode != null) 'country_code': countryCode,
        'limit': limit,
      },
    );
    final items = (response.data!['items'] as List?) ?? const [];
    return items
        .whereType<Map>()
        .map((m) => InstitutionSummary.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  /// Kurum profili.
  /// Backend: GET /api/v1/institutions/:id
  Future<InstitutionDetail> getInstitution(int institutionId) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/$institutionId',
    );
    return InstitutionDetail.fromJson(response.data!);
  }
}

// ============================================================
// MODELLER
// ============================================================

/// Kurum oluşturma başvurusu sonucu — POST cevabı.
class InstitutionFormationResult {
  final String applicationId;
  final String status;
  final String? internalApprovalId;
  final List<Map<String, dynamic>> partners;
  final DateTime? createdAt;

  const InstitutionFormationResult({
    required this.applicationId,
    required this.status,
    this.internalApprovalId,
    this.partners = const [],
    this.createdAt,
  });

  factory InstitutionFormationResult.fromJson(Map<String, dynamic> j) =>
      InstitutionFormationResult(
        applicationId: (j['application_id'] ?? '').toString(),
        status: (j['status'] ?? 'PENDING').toString(),
        internalApprovalId: j['internal_approval_id'] as String?,
        partners: (j['partners'] as List? ?? const [])
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList(),
        createdAt: j['created_at'] != null
            ? DateTime.tryParse(j['created_at'] as String)
            : null,
      );
}

/// Kullanıcının kendi kurum başvurusu satırı.
class InstitutionFormationApplication {
  final String id;
  final String institutionName;
  final String taxNumber;
  final int countryCode;
  final int status;
  final String statusLabel;
  final String? rejectionReason;
  final int? createdInstitutionId;
  final DateTime? createdAt;
  final DateTime? reviewedAt;

  const InstitutionFormationApplication({
    required this.id,
    required this.institutionName,
    required this.taxNumber,
    required this.countryCode,
    required this.status,
    required this.statusLabel,
    this.rejectionReason,
    this.createdInstitutionId,
    this.createdAt,
    this.reviewedAt,
  });

  factory InstitutionFormationApplication.fromJson(Map<String, dynamic> j) =>
      InstitutionFormationApplication(
        id: (j['application_id'] ?? '').toString(),
        institutionName: (j['institution_name'] ?? '').toString(),
        taxNumber: (j['tax_number'] ?? '').toString(),
        countryCode: (j['country_code'] as num?)?.toInt() ?? 0,
        status: (j['status'] as num?)?.toInt() ?? 0,
        statusLabel: (j['status_label'] ?? 'PENDING').toString(),
        rejectionReason: j['rejection_reason'] as String?,
        createdInstitutionId: (j['created_institution_id'] as num?)?.toInt(),
        createdAt: j['created_at'] != null
            ? DateTime.tryParse(j['created_at'] as String)
            : null,
        reviewedAt: j['reviewed_at'] != null
            ? DateTime.tryParse(j['reviewed_at'] as String)
            : null,
      );
}

/// Kurum arama sonucu (özet).
class InstitutionSummary {
  final int institutionId;
  final String institutionName;
  final int countryCode;
  final int legalForm;
  final double reputationScore;
  final bool isVerified;
  final int workerCount;

  const InstitutionSummary({
    required this.institutionId,
    required this.institutionName,
    required this.countryCode,
    required this.legalForm,
    required this.reputationScore,
    required this.isVerified,
    required this.workerCount,
  });

  factory InstitutionSummary.fromJson(Map<String, dynamic> j) =>
      InstitutionSummary(
        institutionId: (j['institution_id'] as num?)?.toInt() ?? 0,
        institutionName: (j['institution_name'] ?? '').toString(),
        countryCode: (j['country_code'] as num?)?.toInt() ?? 0,
        legalForm: (j['legal_form'] as num?)?.toInt() ?? 0,
        reputationScore: (j['reputation_score'] as num?)?.toDouble() ?? 0,
        isVerified: j['is_verified'] == true,
        workerCount: (j['worker_count'] as num?)?.toInt() ?? 0,
      );
}

/// Kurum detayı.
class InstitutionDetail {
  final int institutionId;
  final String institutionName;
  final String taxNumber;
  final String? taxOffice;
  final int legalForm;
  final int countryCode;
  final String? registrationNumber;
  final double boardApprovalThreshold;
  final int currency;
  final double reputationScore;
  final bool isVerified;
  final bool isActive;
  final int complianceStatus;
  final DateTime? createdAt;

  const InstitutionDetail({
    required this.institutionId,
    required this.institutionName,
    required this.taxNumber,
    this.taxOffice,
    required this.legalForm,
    required this.countryCode,
    this.registrationNumber,
    required this.boardApprovalThreshold,
    required this.currency,
    required this.reputationScore,
    required this.isVerified,
    required this.isActive,
    required this.complianceStatus,
    this.createdAt,
  });

  factory InstitutionDetail.fromJson(Map<String, dynamic> j) =>
      InstitutionDetail(
        institutionId: (j['institution_id'] as num?)?.toInt() ?? 0,
        institutionName: (j['institution_name'] ?? '').toString(),
        taxNumber: (j['tax_number'] ?? '').toString(),
        taxOffice: j['tax_office'] as String?,
        legalForm: (j['legal_form'] as num?)?.toInt() ?? 0,
        countryCode: (j['country_code'] as num?)?.toInt() ?? 0,
        registrationNumber: j['registration_number'] as String?,
        boardApprovalThreshold:
            (j['board_approval_threshold'] as num?)?.toDouble() ?? 0.5,
        currency: (j['currency'] as num?)?.toInt() ?? 0,
        reputationScore: (j['reputation_score'] as num?)?.toDouble() ?? 0,
        isVerified: j['is_verified'] == true,
        isActive: j['is_active'] == true,
        complianceStatus: (j['compliance_status'] as num?)?.toInt() ?? 0,
        createdAt: j['created_at'] != null
            ? DateTime.tryParse(j['created_at'] as String)
            : null,
      );
}
