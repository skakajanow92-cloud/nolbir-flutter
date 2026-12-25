import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/forms/form_view_registry.dart';
import '../../../core/widgets/page_aware_scroll_view.dart';
import '../../../models/form_card/form_card.dart';
import '../../../models/form_card/institution_formation_form_card.dart';
import '../application/institution_providers.dart';

/// Kurum oluşturma giriş kartı.
class InstitutionFormationCardView extends ConsumerWidget {
  const InstitutionFormationCardView({super.key});

  static const moduleAccent = Color(0xFF4A6B8A);
  static const _base = Color(0xFF0E1216);
  static const _baseEnd = Color(0xFF161C22);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appsAsync = ref.watch(myFormationApplicationsProvider);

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
          child: PageAwareScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.business_outlined,
                        color: moduleAccent, size: 20),
                    SizedBox(width: 8),
                    Text("Kurum Oluşturma",
                        style: TextStyle(color: Colors.white54, fontSize: 14)),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  "Kendi kurumunu aç",
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  "Kurum oluşturma başvurusu yaparak kendi işletmeni platforma "
                  "taşıyabilirsin. Başvurun platform ekibi tarafından incelenir.",
                  style: TextStyle(color: Colors.white54, fontSize: 13, height: 1.4),
                ),
                const SizedBox(height: 20),
                appsAsync.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: CircularProgressIndicator(color: moduleAccent),
                    ),
                  ),
                  error: (e, _) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      "Başvurular alınamadı: $e",
                      style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                    ),
                  ),
                  data: (apps) {
                    if (apps.isEmpty) return const SizedBox.shrink();
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          "Başvurularım",
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final a in apps) _ApplicationRow(app: a),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: moduleAccent,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    onPressed: () => _openWizard(context),
                    child: const Text("Yeni Kurum Başvurusu"),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openWizard(BuildContext context) {
    const form = InstitutionFormationFormCard(id: "institution_formation");
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (routeContext) => FormViewRegistry.build(routeContext, form),
      ),
    );
  }
}

class _ApplicationRow extends StatelessWidget {
  final dynamic app; // InstitutionFormationApplication
  const _ApplicationRow({required this.app});

  @override
  Widget build(BuildContext context) {
    final color = switch (app.status) {
      0 => Colors.orangeAccent,
      1 => Colors.greenAccent,
      2 => Colors.redAccent,
      _ => Colors.white38,
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        children: [
          Icon(Icons.description_outlined, color: color, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  app.institutionName,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  "${app.taxNumber} · ${app.statusLabel}",
                  style: TextStyle(color: color, fontSize: 11),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}