import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../models/moderation/pending_verification.dart';
import '../application/moderation_providers.dart';
import 'moderation_panel_card_view.dart';
import 'verification_review_view.dart';

class PendingVerificationsView extends ConsumerWidget {
  const PendingVerificationsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pendingAsync = ref.watch(pendingVerificationsProvider);

    return pendingAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline,
                  color: Colors.redAccent, size: 32),
              const SizedBox(height: 12),
              Text(
                "Başvurular alınamadı: $e",
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white54, fontSize: 13),
              ),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: ModerationPanelCardView.accent,
                ),
                onPressed: () =>
                    ref.invalidate(pendingVerificationsProvider),
                child: const Text("Tekrar Dene"),
              ),
            ],
          ),
        ),
      ),
      data: (items) => RefreshIndicator(
        onRefresh: () =>
            ref.read(pendingVerificationsProvider.notifier).refresh(),
        child: items.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    "Bekleyen başvuru yok.",
                    style: TextStyle(color: Colors.white54),
                  ),
                ),
              )
            : ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: items.length,
                itemBuilder: (_, i) => _PendingCard(item: items[i]),
              ),
      ),
    );
  }
}

class _PendingCard extends StatelessWidget {
  final PendingVerification item;
  const _PendingCard({required this.item});

  @override
  Widget build(BuildContext context) {
    return Card(
      color: const Color(0xFF1D1915),
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor:
              ModerationPanelCardView.accent.withValues(alpha: 0.25),
          child: Text(
            item.type,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
        ),
        title: Text(
          item.targetUser.fullName ?? item.targetUser.email,
          style: const TextStyle(color: Colors.white),
        ),
        subtitle: Text(
          item.targetUser.email,
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
        trailing: const Icon(Icons.chevron_right, color: Colors.white54),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => VerificationReviewView(item: item),
          ),
        ),
      ),
    );
  }
}