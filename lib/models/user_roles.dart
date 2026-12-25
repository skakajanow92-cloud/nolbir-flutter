/// `/me` cevabındaki `roles` alanı — kullanıcının worker/ortak/çalışan/
/// platform yöneticisi/moderatör bilgisi. Frontend'in yetki kararları için.
class UserRoles {
  final WorkerInfo? worker;
  final List<Shareholding> shareholdings;
  final List<Employment> employments;
  final RoleFlags flags;
  final WalletCapabilities walletCapabilities;

  const UserRoles({
    this.worker,
    this.shareholdings = const [],
    this.employments = const [],
    this.flags = const RoleFlags(),
    this.walletCapabilities = const WalletCapabilities(),
  });

  factory UserRoles.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const UserRoles();
    return UserRoles(
      worker: json['worker'] is Map
          ? WorkerInfo.fromJson(
              Map<String, dynamic>.from(json['worker'] as Map),
            )
          : null,
      shareholdings: (json['shareholdings'] as List? ?? const [])
          .whereType<Map>()
          .map((m) => Shareholding.fromJson(Map<String, dynamic>.from(m)))
          .toList(),
      employments: (json['employments'] as List? ?? const [])
          .whereType<Map>()
          .map((m) => Employment.fromJson(Map<String, dynamic>.from(m)))
          .toList(),
      flags: json['flags'] is Map
          ? RoleFlags.fromJson(Map<String, dynamic>.from(json['flags'] as Map))
          : const RoleFlags(),
      walletCapabilities: json['wallet_capabilities'] is Map
          ? WalletCapabilities.fromJson(
              Map<String, dynamic>.from(json['wallet_capabilities'] as Map),
            )
          : const WalletCapabilities(),
    );
  }
}

class WorkerInfo {
  final int id;
  final String? workerName;
  final bool isVerified;
  final double? rating;

  const WorkerInfo({
    required this.id,
    this.workerName,
    required this.isVerified,
    this.rating,
  });

  factory WorkerInfo.fromJson(Map<String, dynamic> j) => WorkerInfo(
    id: (j['id'] as num?)?.toInt() ?? 0,
    workerName: j['worker_name'] as String?,
    isVerified: j['is_verified'] == true,
    rating: (j['rating'] as num?)?.toDouble(),
  );
}

class Shareholding {
  final int institutionId;
  final String institutionName;
  final double sharePercentage;
  final int? partnerType; // 0=EQUITY_PARTNER, 1=MANAGING_PARTNER
  final bool boardMember;

  const Shareholding({
    required this.institutionId,
    required this.institutionName,
    required this.sharePercentage,
    this.partnerType,
    this.boardMember = false,
  });

  factory Shareholding.fromJson(Map<String, dynamic> j) => Shareholding(
    institutionId: (j['institution_id'] as num?)?.toInt() ?? 0,
    institutionName: (j['institution_name'] as String?) ?? '',
    sharePercentage: (j['share_percentage'] as num?)?.toDouble() ?? 0,
    partnerType: (j['partner_type'] as num?)?.toInt(),
    boardMember: j['board_member'] == true,
  );
}

class Employment {
  final int institutionId;
  final String institutionName;
  final int?
  positionType; // 0=SALARIED_EMPLOYEE, 1=COMMISSION_WORKER, 2=EQUITY_PARTNER, 3=MANAGING_PARTNER
  final String? jobTitle;
  final int? workMode; // 0=ONSITE, 1=REMOTE, 2=HYBRID

  const Employment({
    required this.institutionId,
    required this.institutionName,
    this.positionType,
    this.jobTitle,
    this.workMode,
  });

  factory Employment.fromJson(Map<String, dynamic> j) => Employment(
    institutionId: (j['institution_id'] as num?)?.toInt() ?? 0,
    institutionName: (j['institution_name'] as String?) ?? '',
    positionType: (j['position_type'] as num?)?.toInt(),
    jobTitle: j['job_title'] as String?,
    workMode: (j['work_mode'] as num?)?.toInt(),
  );
}

class RoleFlags {
  final bool isWorker;
  final bool isVerifiedWorker;
  final bool isShareholder;
  final bool isEmployee;
  final bool isPlatformAdmin;
  final bool isModerator;
  final bool isContentModerator;
  final bool isFinancialModerator;
  final bool canVerifyUsers;
  final bool hasB1;

  const RoleFlags({
    this.isWorker = false,
    this.isVerifiedWorker = false,
    this.isShareholder = false,
    this.isEmployee = false,
    this.isPlatformAdmin = false,
    this.isModerator = false,
    this.isContentModerator = false,
    this.isFinancialModerator = false,
    this.canVerifyUsers = false,
    this.hasB1 = false,
  });

  factory RoleFlags.fromJson(Map<String, dynamic> j) => RoleFlags(
    isWorker: j['is_worker'] == true,
    isVerifiedWorker: j['is_verified_worker'] == true,
    isShareholder: j['is_shareholder'] == true,
    isEmployee: j['is_employee'] == true,
    isPlatformAdmin: j['is_platform_admin'] == true,
    isModerator: j['is_moderator'] == true,
    isContentModerator: j['is_content_moderator'] == true,
    isFinancialModerator: j['is_financial_moderator'] == true,
    canVerifyUsers: j['can_verify_users'] == true,
    hasB1: j['has_b1'] == true,
  );
}

class WalletCapabilities {
  final bool canOpenUserWallet;
  final bool canOpenWorkerWallet;
  final bool canOpenInstitutionWallet;

  const WalletCapabilities({
    this.canOpenUserWallet = true,
    this.canOpenWorkerWallet = false,
    this.canOpenInstitutionWallet = false,
  });

  factory WalletCapabilities.fromJson(Map<String, dynamic> j) =>
      WalletCapabilities(
        canOpenUserWallet: j['can_open_user_wallet'] != false,
        canOpenWorkerWallet: j['can_open_worker_wallet'] == true,
        canOpenInstitutionWallet: j['can_open_institution_wallet'] == true,
      );
}
