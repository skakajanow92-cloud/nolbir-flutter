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