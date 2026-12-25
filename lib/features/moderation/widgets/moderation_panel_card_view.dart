import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/widgets/card_shell.dart';
import '../../../models/feed_card/feed_card.dart';
import '../application/moderation_providers.dart';
import 'moderation_home_view.dart';

/// Profil akışındaki moderatör paneli kartı. `CardShell` ile diğer
/// profil kartlarıyla aynı görsel dili paylaşır — koyu amber vurgu.
class ModerationPanelCardView extends ConsumerWidget {
  final ModerationPanelCard card;
  const ModerationPanelCardView({super.key, required this.card});

  static const accent = Color(0xFFB8860B); // koyu altın/amber
  static const _base = Color(0xFF141210);
  static const _baseEnd = Color(0xFF1D1915);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pendingAsync = ref.watch(pendingVerificationsProvider);
    final pendingCount = pendingAsync.value?.length ?? card.pendingCount;

    return CardShell(
      background: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_base, _baseEnd],
          ),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.shield_outlined,
                  color: accent,
                  size: 40,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                "Moderatör Paneli",
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 22,
                ),
              ),
              if (pendingCount > 0) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    "$pendingCount bekleyen başvuru",
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      bottomContent: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            card.isPlatformAdmin
                ? "Platform yöneticisi olarak tüm başvuruları inceleyebilirsin."
                : card.canContentModerate
                ? "İçerik/sosyal moderasyon başvurularını inceleyebilirsin."
                : card.canFinancialModerate
                ? "Finansal denetim başvurularını inceleyebilirsin."
                : "Moderasyon yetkilerini kullanabilirsin.",
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 14,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 14),
        ],
      ),
      actions: [
        CardActionButton(
          icon: Icons.verified_user_outlined,
          label: "Bekleyenler",
          onTap: () => _openModerationHome(context),
        ),
      ],
    );
  }

  void _openModerationHome(BuildContext context) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const ModerationHomeView()));
  }
}
