import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/forms/form_view_registry.dart';
import '../../../data/repositories/institution_repository.dart';
import '../../../models/form_card/employment_application_form_card.dart';
import '../../../models/form_card/form_card.dart';
import 'institution_search_view.dart';

/// Çalışma başvurusu giriş kartı.
class EmploymentApplicationCardView extends ConsumerWidget {
  const EmploymentApplicationCardView({super.key});

  static const moduleAccent = Color(0xFF4A7A5C);
  static const _base = Color(0xFF0E1511);
  static const _baseEnd = Color(0xFF161F19);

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
                    Icon(Icons.work_outline,
                        color: moduleAccent, size: 20),
                    SizedBox(width: 8),
                    Text("İş Başvurusu",
                        style: TextStyle(color: Colors.white54, fontSize: 14)),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  "Bir kurumda çalış",
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  "Platformdaki bir kurumda maaşlı veya komisyonlu çalışan olarak "
                  "başvuru yapabilirsin. Kurumu seç, pozisyonu belirt, başvurunu gönder.",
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

    final form = EmploymentApplicationFormCard(
      id: "employment_application_${selected.institutionId}",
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