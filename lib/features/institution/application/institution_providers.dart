import 'dart:typed_data';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../data/repositories/institution_repository.dart';

part 'institution_providers.g.dart';

@riverpod
InstitutionRepository institutionRepository(Ref ref) => InstitutionRepository();

// ============================================================
// KURUM OLUŞTURMA TASLAĞI
// ============================================================

/// Wizard adımları arasında state korunur. Dosyalar `Uint8List` olarak tutulur.
class InstitutionFormationDraftState {
  // Temel bilgiler
  final String institutionName;
  final String taxNumber;
  final String taxOffice;
  final int? countryCode;
  final String registrationNumber;
  final int legalForm;
  final double boardApprovalThreshold;
  final String officeAddress;
  final double? officeLat;
  final double? officeLng;

  // Lisanslar + para birimleri
  final List<int> licenses;
  final List<int> walletCurrencies;
  final int? currencyCode;

  // Ortaklar: [{email, contribution_percentage, position_type, board_member}]
  final List<FormationPartner> partners;

  // Banka hesapları: [{currency_code, initial_balance, account_role}]
  final List<FormationBankAccount> bankAccounts;

  // Partner bankalar: [{licensed_bank_id, valid_from, valid_until}]
  final List<FormationPartnerBank> partnerBanks;

  // Dosyalar
  final Uint8List? incorporationContractBytes;
  final String? incorporationContractFileName;
  final Uint8List? tradeRegistryGazetteBytes;
  final String? tradeRegistryGazetteFileName;

  const InstitutionFormationDraftState({
    this.institutionName = '',
    this.taxNumber = '',
    this.taxOffice = '',
    this.countryCode,
    this.registrationNumber = '',
    this.legalForm = 0,
    this.boardApprovalThreshold = 0.5,
    this.officeAddress = '',
    this.officeLat,
    this.officeLng,
    this.licenses = const [],
    this.walletCurrencies = const [],
    this.currencyCode,
    this.partners = const [],
    this.bankAccounts = const [],
    this.partnerBanks = const [],
    this.incorporationContractBytes,
    this.incorporationContractFileName,
    this.tradeRegistryGazetteBytes,
    this.tradeRegistryGazetteFileName,
  });

  InstitutionFormationDraftState copyWith({
    String? institutionName,
    String? taxNumber,
    String? taxOffice,
    int? countryCode,
    bool clearCountryCode = false,
    String? registrationNumber,
    int? legalForm,
    double? boardApprovalThreshold,
    String? officeAddress,
    double? officeLat,
    double? officeLng,
    List<int>? licenses,
    List<int>? walletCurrencies,
    int? currencyCode,
    bool clearCurrencyCode = false,
    List<FormationPartner>? partners,
    List<FormationBankAccount>? bankAccounts,
    List<FormationPartnerBank>? partnerBanks,
    Uint8List? incorporationContractBytes,
    String? incorporationContractFileName,
    Uint8List? tradeRegistryGazetteBytes,
    String? tradeRegistryGazetteFileName,
  }) {
    return InstitutionFormationDraftState(
      institutionName: institutionName ?? this.institutionName,
      taxNumber: taxNumber ?? this.taxNumber,
      taxOffice: taxOffice ?? this.taxOffice,
      countryCode: clearCountryCode ? null : (countryCode ?? this.countryCode),
      registrationNumber: registrationNumber ?? this.registrationNumber,
      legalForm: legalForm ?? this.legalForm,
      boardApprovalThreshold:
          boardApprovalThreshold ?? this.boardApprovalThreshold,
      officeAddress: officeAddress ?? this.officeAddress,
      officeLat: officeLat ?? this.officeLat,
      officeLng: officeLng ?? this.officeLng,
      licenses: licenses ?? this.licenses,
      walletCurrencies: walletCurrencies ?? this.walletCurrencies,
      currencyCode: clearCurrencyCode
          ? null
          : (currencyCode ?? this.currencyCode),
      partners: partners ?? this.partners,
      bankAccounts: bankAccounts ?? this.bankAccounts,
      partnerBanks: partnerBanks ?? this.partnerBanks,
      incorporationContractBytes:
          incorporationContractBytes ?? this.incorporationContractBytes,
      incorporationContractFileName:
          incorporationContractFileName ?? this.incorporationContractFileName,
      tradeRegistryGazetteBytes:
          tradeRegistryGazetteBytes ?? this.tradeRegistryGazetteBytes,
      tradeRegistryGazetteFileName:
          tradeRegistryGazetteFileName ?? this.tradeRegistryGazetteFileName,
    );
  }

  /// Formun gönderilebilir olup olmadığı — zorunlu alanlar dolu mu?
  bool get isComplete =>
      institutionName.trim().isNotEmpty &&
      taxNumber.trim().isNotEmpty &&
      countryCode != null &&
      officeAddress.trim().isNotEmpty &&
      currencyCode != null &&
      licenses.isNotEmpty &&
      partners.isNotEmpty &&
      walletCurrencies.isNotEmpty &&
      incorporationContractBytes != null &&
      tradeRegistryGazetteBytes != null;

  /// Eksik alanların listesi — UI'da göstermek için.
  List<String> get missingItems {
    final m = <String>[];
    if (institutionName.trim().isEmpty) m.add('kurum adı');
    if (taxNumber.trim().isEmpty) m.add('vergi no');
    if (countryCode == null) m.add('ülke');
    if (officeAddress.trim().isEmpty) m.add('adres');
    if (currencyCode == null) m.add('ana para birimi');
    if (licenses.isEmpty) m.add('lisans');
    if (partners.isEmpty) m.add('ortak');
    if (walletCurrencies.isEmpty) m.add('cüzdan para birimleri');
    if (incorporationContractBytes == null) m.add('kuruluş sözleşmesi');
    if (tradeRegistryGazetteBytes == null) m.add('ticaret sicil gazetesi');
    return m;
  }
}

/// Ortak taslak satırı.
class FormationPartner {
  final String email;
  final double contributionPercentage;
  final int positionType; // 2=EQUITY_PARTNER, 3=MANAGING_PARTNER
  final bool boardMember;

  const FormationPartner({
    required this.email,
    required this.contributionPercentage,
    this.positionType = 2,
    this.boardMember = true,
  });

  FormationPartner copyWith({
    String? email,
    double? contributionPercentage,
    int? positionType,
    bool? boardMember,
  }) => FormationPartner(
    email: email ?? this.email,
    contributionPercentage:
        contributionPercentage ?? this.contributionPercentage,
    positionType: positionType ?? this.positionType,
    boardMember: boardMember ?? this.boardMember,
  );

  Map<String, dynamic> toJson() => {
    'email': email.trim().toLowerCase(),
    'contribution_percentage': contributionPercentage,
    'position_type': positionType,
    'board_member': boardMember,
  };
}

/// Banka hesabı taslak satırı.
class FormationBankAccount {
  final int currencyCode;
  final String initialBalance;
  final int accountRole;

  const FormationBankAccount({
    required this.currencyCode,
    this.initialBalance = '0',
    this.accountRole = 2,
  });

  Map<String, dynamic> toJson() => {
    'currency_code': currencyCode,
    'initial_balance': initialBalance,
    'account_role': accountRole,
  };
}

/// Partner banka taslak satırı.
class FormationPartnerBank {
  final int licensedBankId;
  final String? validFrom;
  final String? validUntil;

  const FormationPartnerBank({
    required this.licensedBankId,
    this.validFrom,
    this.validUntil,
  });

  Map<String, dynamic> toJson() => {
    'licensed_bank_id': licensedBankId,
    if (validFrom != null) 'valid_from': validFrom,
    if (validUntil != null) 'valid_until': validUntil,
  };
}

@riverpod
class InstitutionFormationDraft extends _$InstitutionFormationDraft {
  @override
  InstitutionFormationDraftState build() =>
      const InstitutionFormationDraftState();

  void updateBasics({
    String? institutionName,
    String? taxNumber,
    String? taxOffice,
    int? countryCode,
    String? registrationNumber,
    int? legalForm,
    double? boardApprovalThreshold,
    String? officeAddress,
    double? officeLat,
    double? officeLng,
    int? currencyCode,
  }) {
    state = state.copyWith(
      institutionName: institutionName,
      taxNumber: taxNumber,
      taxOffice: taxOffice,
      countryCode: countryCode,
      registrationNumber: registrationNumber,
      legalForm: legalForm,
      boardApprovalThreshold: boardApprovalThreshold,
      officeAddress: officeAddress,
      officeLat: officeLat,
      officeLng: officeLng,
      currencyCode: currencyCode,
    );
  }

  void updateLicenses(List<int> licenses) {
    state = state.copyWith(licenses: licenses);
  }

  void updateWalletCurrencies(List<int> currencies) {
    state = state.copyWith(walletCurrencies: currencies);
  }

  void addPartner(FormationPartner partner) {
    state = state.copyWith(partners: [...state.partners, partner]);
  }

  void removePartner(String email) {
    state = state.copyWith(
      partners: state.partners
          .where((p) => p.email.toLowerCase() != email.toLowerCase())
          .toList(),
    );
  }

  void addBankAccount(FormationBankAccount account) {
    state = state.copyWith(bankAccounts: [...state.bankAccounts, account]);
  }

  void removeBankAccount(int index) {
    final list = [...state.bankAccounts]..removeAt(index);
    state = state.copyWith(bankAccounts: list);
  }

  void addPartnerBank(FormationPartnerBank bank) {
    state = state.copyWith(partnerBanks: [...state.partnerBanks, bank]);
  }

  void removePartnerBank(int index) {
    final list = [...state.partnerBanks]..removeAt(index);
    state = state.copyWith(partnerBanks: list);
  }

  void setIncorporationContract(Uint8List bytes, String fileName) {
    state = state.copyWith(
      incorporationContractBytes: bytes,
      incorporationContractFileName: fileName,
    );
  }

  void setTradeRegistryGazette(Uint8List bytes, String fileName) {
    state = state.copyWith(
      tradeRegistryGazetteBytes: bytes,
      tradeRegistryGazetteFileName: fileName,
    );
  }

  void reset() {
    state = const InstitutionFormationDraftState();
  }
}

/// Kullanıcının kendi kurum başvuruları.
@riverpod
Future<List<InstitutionFormationApplication>> myFormationApplications(Ref ref) {
  return ref.watch(institutionRepositoryProvider).listMyFormationApplications();
}

/// Kurum arama — query family.
@riverpod
Future<List<InstitutionSummary>> institutionSearch(Ref ref, String q) {
  return ref.watch(institutionRepositoryProvider).searchInstitutions(q: q);
}
