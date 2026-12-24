import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nolbir/models/user_roles.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/network/enum_providers.dart';
import '../../../models/feed_card/feed_card.dart';
import '../../../models/wallet.dart';
import '../../../core/utils/formatters.dart';
import '../application/profile_providers.dart';

/// Cüzdan Profili — ikinci profil modülü.
///
/// TASARIM NOTU: `CardShell`'in sabit background/bottomContent/actions
/// slotları bu kart için yeterince esnek değil (yatay kaydırmalı hesap ve
/// kredi kartı listeleri tam genişlik istiyor) — bu yüzden bilinçli olarak
/// `CardShell` kullanılmadı, tamamen özel bir tam ekran layout kuruldu.
/// Bu, sistemin "her kart türü CardShell'e mecbur değil, kendi düzenini
/// kurabilir" esnekliğinin somut örneği.
///
/// Modül vurgu rengi: koyu zümrüt yeşili — Temel Bilgiler kartının
/// bordosundan bilinçli olarak farklı, "mali/güven" hissi veriyor.
class WalletProfileCardView extends StatelessWidget {
  final WalletProfileCard card;

  const WalletProfileCardView({super.key, required this.card});

  static const moduleAccent = Color(0xFF1F6F5C);
  static const _base = Color(0xFF0F1210);
  static const _baseEnd = Color(0xFF161B19);

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;

    return SizedBox(
      width: size.width,
      height: size.height,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_base, _baseEnd],
          ),
        ),
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: _Header(card: card),
              ),
              const SizedBox(height: 28),
              if (card.hasLiveWallets)
                _LiveWalletsBody(wallets: card.wallets)
              else ...[
                // Eski mock fallback — backend modül profilleri gelene kadar
                _SectionLabel(text: "Hesaplarım (${card.accounts.length})"),
                const SizedBox(height: 12),
                SizedBox(
                  height: 152,
                  child: card.accounts.isEmpty
                      ? const _EmptyHint(text: "Henüz bağlı hesap yok")
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          scrollDirection: Axis.horizontal,
                          itemCount: card.accounts.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 12),
                          itemBuilder: (_, i) =>
                              _AccountMiniCard(account: card.accounts[i]),
                        ),
                ),
                const SizedBox(height: 28),
                _SectionLabel(
                  text: "Kredi Kartlarım (${card.creditCards.length})",
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 152,
                  child: card.creditCards.isEmpty
                      ? const _EmptyHint(text: "Henüz kayıtlı kredi kartı yok")
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          scrollDirection: Axis.horizontal,
                          itemCount: card.creditCards.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 12),
                          itemBuilder: (_, i) =>
                              _CreditCardMiniCard(card: card.creditCards[i]),
                        ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final WalletProfileCard card;
  const _Header({required this.card});

  @override
  Widget build(BuildContext context) {
    final total = card.hasLiveWallets
        ? card.walletsTotalBalance
        : card.totalBalance;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(
              Icons.account_balance_wallet_outlined,
              color: WalletProfileCardView.moduleAccent,
              size: 20,
            ),
            SizedBox(width: 8),
            Text(
              "Cüzdan",
              style: TextStyle(color: Colors.white54, fontSize: 14),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          "${total.toStringAsFixed(2)} TRY",
          style: const TextStyle(
            color: Colors.white,
            fontSize: 32,
            fontWeight: FontWeight.w700,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 2),
        const Text(
          "toplam bakiye",
          style: TextStyle(color: Colors.white38, fontSize: 13),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel({required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white70,
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  final String text;
  const _EmptyHint({required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          text,
          style: const TextStyle(color: Colors.white38, fontSize: 13),
        ),
      ),
    );
  }
}

class _AccountMiniCard extends StatelessWidget {
  final BankAccount account;
  const _AccountMiniCard({required this.account});

  @override
  Widget build(BuildContext context) {
    final color = _bankColor(account.bankName);
    final isTimeDeposit = account.type == BankAccountType.timeDeposit;

    return Container(
      width: 190,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  account.bankName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _TypeBadge(label: account.type.label, color: color),
            ],
          ),
          const Spacer(),
          Text(
            "${account.balance.toStringAsFixed(2)} ${account.currency}",
            style: const TextStyle(
              color: Colors.white,
              fontSize: 19,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          if (isTimeDeposit && account.maturityDate != null)
            Text(
              "Vade: ${formatDate(account.maturityDate!)}"
              "${account.interestRate != null ? ' · %${account.interestRate}' : ''}",
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            )
          else
            const Text(
              "Anında kullanılabilir",
              style: TextStyle(color: Colors.white38, fontSize: 11),
            ),
        ],
      ),
    );
  }
}

class _TypeBadge extends StatelessWidget {
  final String label;
  final Color color;
  const _TypeBadge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _CreditCardMiniCard extends StatelessWidget {
  final BankCreditCard card;
  const _CreditCardMiniCard({required this.card});

  @override
  Widget build(BuildContext context) {
    final color = _bankColor(card.bankName);

    return Container(
      width: 230,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color, color.withValues(alpha: 0.55)],
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  card.bankName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
              const Icon(Icons.credit_card, color: Colors.white70, size: 18),
            ],
          ),
          const Spacer(),
          Text(
            card.maskedNumber,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              letterSpacing: 1.5,
            ),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: card.usageRatio,
              minHeight: 5,
              backgroundColor: Colors.white24,
              valueColor: const AlwaysStoppedAnimation(Colors.white),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            "${card.available.toStringAsFixed(0)} ${card.currency} kullanılabilir",
            style: const TextStyle(color: Colors.white70, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

// Banka başına sabit, elle seçilmiş uyumlu bir palet — rastgele/asorti
// renk karmaşasından kaçınmak için (bkz. frontend-design ilkeleri).
const _bankPalette = <Color>[
  Color(0xFF2F5233),
  Color(0xFF1F3B57),
  Color(0xFF5C3A21),
  Color(0xFF4A2545),
  Color(0xFF203A43),
];

Color _bankColor(String bankName) {
  final index = bankName.hashCode.abs() % _bankPalette.length;
  return _bankPalette[index];
}

class _LiveWalletsBody extends ConsumerWidget {
  final List<WalletAccount> wallets;
  const _LiveWalletsBody({required this.wallets});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  "Cüzdanlarım (${wallets.length})",
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _showCreateDialog(context, ref, wallets),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text("Yeni"),
                  style: TextButton.styleFrom(
                    foregroundColor: WalletProfileCardView.moduleAccent,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              itemCount: wallets.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, i) => _WalletRow(wallet: wallets[i]),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showCreateDialog(
    BuildContext context,
    WidgetRef ref,
    List<WalletAccount> existing,
  ) async {
    // 1) Enum'ları çek
    final Map<String, Map<int, String>> enums;
    try {
      enums = await ref.read(enumsProvider('currency_code,wallet_type').future);
    } on ApiException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Enum listesi alınamadı: ${e.message}")),
        );
      }
      return;
    }

    final currencyMap = enums['currency_code'] ?? const <int, String>{};
    final walletTypeMap = enums['wallet_type'] ?? const <int, String>{};

    // 2) Kullanıcının yetkilerini al (header card'daki roles'ten)
    final headerCard = ref
        .read(profileFeedProvider)
        .value
        ?.whereType<ProfileHeaderCard>()
        .firstOrNull;
    final capabilities =
        headerCard?.roles.walletCapabilities ?? const WalletCapabilities();

    // 3) Açılabilecek wallet_type'ları belirle — sadece yetkili olduklarımız
    final allowedTypes = <(int, String)>[];
    for (final entry in walletTypeMap.entries) {
      final code = entry.key;
      final label = entry.value;
      if (label == 'USER' && capabilities.canOpenUserWallet) {
        allowedTypes.add((code, label));
      } else if (label == 'WORKER' && capabilities.canOpenWorkerWallet) {
        allowedTypes.add((code, label));
      } else if (label == 'INSTITUTION' &&
          capabilities.canOpenInstitutionWallet) {
        allowedTypes.add((code, label));
      }
    }

    if (allowedTypes.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Cüzdan açma yetkiniz yok")),
        );
      }
      return;
    }

    // 4) Currency listesi — tüm currency'ler (SAP dahil)
    final userCurrencies = currencyMap.entries
        .map((e) => (code: e.key, label: e.value))
        .toList();

    // 5) Seçili wallet_type'a göre mevcut cüzdanları filtrele
    //    (USER cüzdanı ile WORKER cüzdanı aynı currency'de ayrı ayrı olabilir)
    int selectedTypeCode = allowedTypes.first.$1;
    int selectedCurrency = userCurrencies.first.code;

    // Dialog'da her iki dropdown'ı da göster; currency listesi
    // seçili wallet_type'a göre filtrelenir.
    List<({int code, String label})> availableCurrenciesForType(int typeCode) {
      final existingCodes = existing
          .where(
            (w) => w.walletType == _walletTypeLabel(walletTypeMap, typeCode),
          )
          .map((w) => w.currency)
          .toSet();
      return userCurrencies
          .where((c) => !existingCodes.contains(c.code))
          .toList();
    }

    var availableCurrencies = availableCurrenciesForType(selectedTypeCode);
    if (availableCurrencies.isEmpty) {
      // İlk seçilen tipte currency kalmamışsa sonraki tipe geç
      for (final t in allowedTypes.skip(1)) {
        final list = availableCurrenciesForType(t.$1);
        if (list.isNotEmpty) {
          selectedTypeCode = t.$1;
          availableCurrencies = list;
          break;
        }
      }
    }
    if (availableCurrencies.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Açılabilecek cüzdan kalmadı")),
        );
      }
      return;
    }
    selectedCurrency = availableCurrencies.first.code;

    final ok = await showDialog<bool>(
      // ignore: use_build_context_synchronously
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          backgroundColor: const Color(0xFF161B19),
          title: const Text(
            "Yeni cüzdan",
            style: TextStyle(color: Colors.white),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (allowedTypes.length > 1) ...[
                const Text(
                  "Cüzdan türü:",
                  style: TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 8),
                DropdownButton<int>(
                  value: selectedTypeCode,
                  isExpanded: true,
                  dropdownColor: const Color(0xFF161B19),
                  style: const TextStyle(color: Colors.white),
                  items: allowedTypes
                      .map(
                        (t) => DropdownMenuItem(value: t.$1, child: Text(t.$2)),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    final list = availableCurrenciesForType(v);
                    if (list.isEmpty) return;
                    setState(() {
                      selectedTypeCode = v;
                      availableCurrencies = list;
                      selectedCurrency = list.first.code;
                    });
                  },
                ),
                const SizedBox(height: 16),
              ],
              const Text(
                "Para birimi:",
                style: TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 8),
              DropdownButton<int>(
                value: selectedCurrency,
                isExpanded: true,
                dropdownColor: const Color(0xFF161B19),
                style: const TextStyle(color: Colors.white),
                items: availableCurrencies
                    .map(
                      (c) =>
                          DropdownMenuItem(value: c.code, child: Text(c.label)),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => selectedCurrency = v);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text("Vazgeç"),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: WalletProfileCardView.moduleAccent,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text("Oluştur"),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;

    try {
      await ref
          .read(profileFeedProvider.notifier)
          .createWallet(
            currencyCode: selectedCurrency,
            walletType: selectedTypeCode,
          );
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text("Cüzdan oluşturuldu")));
      }
    } on ApiException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  String _walletTypeLabel(Map<int, String> walletTypeMap, int code) {
    return walletTypeMap[code] ?? '';
  }
}

class _WalletRow extends StatelessWidget {
  final WalletAccount wallet;
  const _WalletRow({required this.wallet});

  @override
  Widget build(BuildContext context) {
    final color = _bankColor(wallet.walletType);
    final isActive = wallet.walletStatus == 'ACTIVE';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(
            Icons.account_balance_wallet_outlined,
            color: isActive ? Colors.greenAccent : Colors.redAccent,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  wallet.walletType,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  wallet.walletNumber,
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ],
            ),
          ),
          Text(
            '${formatMoney(wallet.balanceValue, decimals: 2)} ${wallet.currencyCode}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
