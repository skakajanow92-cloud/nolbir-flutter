import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/institution_repository.dart';
import '../application/institution_providers.dart';

/// Kurum seçim ekranı — ortaklık/çalışma kartlarından açılır.
/// Üstte arama input'u (hızlı filtre), altında tüm aktif kurumlar listesi.
/// Arama yazılınca liste filtrelenir; boşken tüm kurumlar görünür.
class InstitutionSearchView extends ConsumerStatefulWidget {
  const InstitutionSearchView({super.key});

  @override
  ConsumerState<InstitutionSearchView> createState() =>
      _InstitutionSearchViewState();
}

class _InstitutionSearchViewState extends ConsumerState<InstitutionSearchView> {
  final _controller = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // _query boşken tüm kurumlar (q='' backend'de filtre yok — tüm aktif kurumlar)
    final resultsAsync = ref.watch(institutionSearchProvider(_query));

    return Scaffold(
      backgroundColor: const Color(0xFF0E1216),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0E1216),
        title: const Text("Kurum Seç"),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: _controller,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: "Kurum adı veya vergi no ile ara",
                hintStyle: const TextStyle(color: Colors.white38),
                prefixIcon: const Icon(Icons.search, color: Colors.white54),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, color: Colors.white54),
                        onPressed: () {
                          _controller.clear();
                          setState(() => _query = '');
                        },
                      )
                    : null,
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Colors.white24),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFF4A6B8A)),
                ),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: resultsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.error_outline,
                        color: Colors.redAccent,
                        size: 32,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        "Kurumlar alınamadı: $e",
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF4A6B8A),
                        ),
                        onPressed: () =>
                            ref.invalidate(institutionSearchProvider(_query)),
                        child: const Text("Tekrar Dene"),
                      ),
                    ],
                  ),
                ),
              ),
              data: (items) {
                if (items.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _query.trim().isEmpty
                            ? "Henüz kayıtlı kurum yok"
                            : "Bu aramayla eşleşen kurum bulunamadı",
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white38,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  );
                }
                return RefreshIndicator(
                  onRefresh: () async {
                    ref.invalidate(institutionSearchProvider(_query));
                  },
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final inst = items[i];
                      return _InstitutionTile(
                        institution: inst,
                        onTap: () => Navigator.of(context).pop(inst),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _InstitutionTile extends StatelessWidget {
  final InstitutionSummary institution;
  final VoidCallback onTap;

  const _InstitutionTile({required this.institution, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      tileColor: Colors.white.withValues(alpha: 0.04),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Colors.white12),
      ),
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: const Color(0xFF4A6B8A).withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Icon(Icons.business_outlined, color: Colors.white70),
      ),
      title: Text(
        institution.institutionName,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w600,
          fontSize: 14,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Row(
          children: [
            if (institution.isVerified) ...[
              const Icon(Icons.verified, color: Colors.greenAccent, size: 14),
              const SizedBox(width: 4),
            ],
            Text(
              "${institution.isVerified ? 'Doğrulanmış' : 'Doğrulanmamış'} · "
              "${institution.workerCount} çalışan · "
              "★ ${institution.reputationScore.toStringAsFixed(1)}",
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ],
        ),
      ),
      trailing: const Icon(Icons.chevron_right, color: Colors.white54),
      onTap: onTap,
    );
  }
}
