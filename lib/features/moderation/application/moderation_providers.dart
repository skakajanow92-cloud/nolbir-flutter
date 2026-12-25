import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../data/repositories/moderation_repository.dart';
import '../../../models/moderation/pending_verification.dart';

part 'moderation_providers.g.dart';

@riverpod
ModerationRepository moderationRepository(Ref ref) => ModerationRepository();

/// Bekleyen doğrulama başvuruları — moderatör panelinin ana veri kaynağı.
/// `ModerationPanelCardView` bunu izleyip bekleyen sayıyı gösterir;
/// `PendingVerificationsView` listeyi gösterir.
@riverpod
class PendingVerifications extends _$PendingVerifications {
  @override
  Future<List<PendingVerification>> build() {
    return ref.read(moderationRepositoryProvider).fetchPendingVerifications();
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
    await future;
  }

  Future<void> approve(
    String approvalId, {
    String? notes,
    String? validUntil,
    String? sessionId,
  }) async {
    await ref.read(moderationRepositoryProvider).approveVerification(
          approvalId: approvalId,
          reviewerNotes: notes,
          validUntil: validUntil,
          sessionId: sessionId,
        );
    await refresh();
  }

  Future<void> reject(String approvalId, String reason) async {
    await ref.read(moderationRepositoryProvider).rejectVerification(
          approvalId: approvalId,
          rejectionReason: reason,
        );
    await refresh();
  }
}