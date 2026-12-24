/// Cüzdan modülünde kullanılan hesap türü.
enum BankAccountType { checking, timeDeposit }

extension BankAccountTypeLabel on BankAccountType {
  String get label => switch (this) {
    BankAccountType.checking => "Vadesiz",
    BankAccountType.timeDeposit => "Vadeli",
  };
}

/// Bir bankadaki tek bir hesap (vadesiz ya da vadeli).
class BankAccount {
  final String id;
  final String bankName;
  final BankAccountType type;
  final double balance;
  final String currency;
  final double? interestRate; // yıllık faiz oranı — sadece vadeli hesaplarda
  final DateTime? maturityDate; // vade tarihi — sadece vadeli hesaplarda

  const BankAccount({
    required this.id,
    required this.bankName,
    required this.type,
    required this.balance,
    this.currency = "TRY",
    this.interestRate,
    this.maturityDate,
  });
}

/// Bir bankadan alınmış kredi kartı ve limiti.
class BankCreditCard {
  final String id;
  final String bankName;
  final String maskedNumber; // örn. **** 4417
  final double limit;
  final double used;
  final String currency;

  const BankCreditCard({
    required this.id,
    required this.bankName,
    required this.maskedNumber,
    required this.limit,
    required this.used,
    this.currency = "TRY",
  });

  double get available => limit - used;
  double get usageRatio => limit == 0 ? 0 : (used / limit).clamp(0, 1);
}

/// Backend'in `user.wallets` dizisinden gelen tek cüzdan kaydı.
/// `balance` String gelir (Postgres numeric → string, hassasiyet için);
/// UI'da `double.tryParse` ile kullanılır.
class WalletAccount {
  final String id; // UUID
  final String walletNumber;
  final String walletType; // "USER" | "INSTITUTION" | "WORKER" (label)
  final int currency; // smallint kod (PG'ye yazılacak)
  final String currencyCode; // "TRY" | "USD" | ... (label, gösterim için)
  final String balance; // "100.00"
  final String walletStatus; // "ACTIVE" | ...

  const WalletAccount({
    required this.id,
    required this.walletNumber,
    required this.walletType,
    required this.currency,
    required this.currencyCode,
    required this.balance,
    required this.walletStatus,
  });

  factory WalletAccount.fromJson(Map<String, dynamic> json) => WalletAccount(
    id: (json['id'] ?? '').toString(),
    walletNumber: (json['wallet_number'] ?? '').toString(),
    walletType: (json['wallet_type'] ?? '').toString(),
    currency: _asInt(json['currency']),
    currencyCode: (json['currency_code'] ?? '').toString(),
    balance: (json['balance'] ?? '0.00').toString(),
    walletStatus: (json['wallet_status'] ?? '').toString(),
  );

  double get balanceValue => double.tryParse(balance) ?? 0.0;

  static int _asInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }
}

/// Backend `currency_code` enum'u (01_core.json).
/// `SAP` (0) kullanıcı cüzdanı için uygun değil — dropdown'da gösterilmez.
class CurrencyCode {
  final int code;
  final String label;
  const CurrencyCode(this.code, this.label);
}
