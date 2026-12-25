import 'package:flutter/material.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/detail_kit.dart';
import '../../../../models/feed_card/feed_card.dart';
import '../widgets/wallet_profile_card_view.dart';

/// Cüzdan modülünün masaüstü detay paneli görünümü: tüm hesaplar ve kredi kartları.
Widget buildWalletDetail(BuildContext context, WalletProfileCard card) {
  const accent = WalletProfileCardView.moduleAccent;

  if (!card.hasLiveWallets) {
    return DetailPage(
      title: 'Cüzdan',
      subtitle: 'Henüz cüzdan yok',
      icon: Icons.account_balance_wallet_outlined,
      accent: accent,
      children: [
        DetailEmpty(
          'Cüzdan açmak için B1 (kimlik) doğrulaması gerekli. '
          'Doğrulama Merkezi\'nden B1 başvurusu yapabilirsin.',
        ),
      ],
    );
  }

  final total = card.walletsTotalBalance;
  final subtitle = '${formatMoney(total, decimals: 2)} TRY toplam bakiye';

  return DetailPage(
    title: 'Cüzdan',
    subtitle: subtitle,
    icon: Icons.account_balance_wallet_outlined,
    accent: accent,
    children: [
      DetailSection(
        title: 'Cüzdanlar (${card.wallets.length})',
        children: [
          for (final w in card.wallets)
            DetailItem(
              accent: accent,
              icon: Icons.account_balance_wallet_outlined,
              title: w.walletType,
              subtitle: w.walletNumber,
              rows: [
                DetailRow(
                  label: 'Bakiye',
                  value:
                      '${formatMoney(w.balanceValue, decimals: 2)} ${w.currencyCode}',
                  emphasize: true,
                ),
                DetailRow(label: 'Durum', value: w.walletStatus),
              ],
            ),
        ],
      ),
      // Eski mock Hesaplar/Kredi Kartları bölümlerini kaldır — accounts/creditCards boş
    ],
  );
}
