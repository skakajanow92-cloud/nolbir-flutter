import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nolbir/data/repositories/institution_repository.dart';

import '../../../core/forms/form_view_registry.dart';
import '../../../models/form_card/form_card.dart';
import '../../../models/form_card/partnership_application_form_card.dart';
import 'institution_search_view.dart';

/// Ortaklık başvurusu giriş kartı.
class PartnershipApplicationCardView extends ConsumerWidget {
  const PartnershipApplicationCardView({super.key});

  static const moduleAccent = Color(0xFF8A5A2E);
  static const _base = Color(0xFF120E09);
  static const _baseEnd = Color(0xFF1A140D);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SizedBox.expand(
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_base, _baseEnd],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 8),
                const Row(
                  children: [
                    Icon(Icons.handshake_outlined,
                        color: moduleAccent, size: 20),
                    SizedBox(width: 8),
                    Text("Ortaklık",
                        style: TextStyle(color: Colors.white54, fontSize: 14)),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  "Bir kuruma ortak ol",
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  "Platformdaki bir kuruma ortak olmak için başvuru yapabilirsin. "
                  "Kurumu seç, katkını belirt, başvurunu gönder.",
                  style: TextStyle(color: Colors.white54, fontSize: 13, height: 1.4),
                ),
                const Spacer(),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: moduleAccent,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    onPressed: () => _openSearch(context),
                    child: const Text("Kurum Seç ve Başvur"),
                  ),
                ),
                const SizedBox(height: 32),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openSearch(BuildContext context) async {
    final selected = await Navigator.of(context).push<InstitutionSummary>(
      MaterialPageRoute(builder: (_) => const InstitutionSearchView()),
    );
    if (selected == null || !context.mounted) return;

    final form = PartnershipApplicationFormCard(
      id: "partnership_application_${selected.institutionId}",
      institutionId: selected.institutionId,
      institutionName: selected.institutionName,
    );
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (routeContext) => FormViewRegistry.build(routeContext, form),
      ),
    );
  }
}