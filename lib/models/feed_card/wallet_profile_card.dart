import '../wallet.dart';
import 'base.dart';

class WalletProfileCard extends FeedCard implements Collectible {
  final List<BankAccount> accounts;
  final List<BankCreditCard> creditCards;

  /// Backend'in `user.wallets` dizisi. Boşsa view mock `accounts`/
  /// `creditCards` fallback'ine düşer (backend modül profilleri henüz
  /// genişlemedi).
  final List<WalletAccount> wallets;

  const WalletProfileCard({
    required String id,
    this.accounts = const [],
    this.creditCards = const [],
    this.wallets = const [],
  }) : super(id);

  double get totalBalance => accounts.fold(0.0, (sum, a) => sum + a.balance);

  /// `wallets` doluysa gerçek toplam bakiye; değilse eski mock toplamı.
  double get walletsTotalBalance =>
      wallets.fold(0.0, (sum, w) => sum + w.balanceValue);

  bool get hasLiveWallets => wallets.isNotEmpty;

  @override
  (String, String) toCollectionPreview() => ("Cüzdan Profili", "");
}
