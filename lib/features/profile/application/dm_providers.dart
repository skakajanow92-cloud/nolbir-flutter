import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../data/repositories/dm_repository.dart';
import '../../../models/dm.dart';

part 'dm_providers.g.dart';

@riverpod
DmRepository dmRepository(Ref ref) => DmRepository();

@riverpod
class DmThreads extends _$DmThreads {
  @override
  Future<List<DmThread>> build() async {
    final repo = ref.watch(dmRepositoryProvider);
    final out = await repo.listThreads(limit: 50);
    return ((out['threads'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => DmThread.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
    await future;
  }
}

@riverpod
class DmMessages extends _$DmMessages {
  @override
  Future<List<DmMessage>> build(String threadId) async {
    final repo = ref.watch(dmRepositoryProvider);
    final out = await repo.listMessages(threadId, limit: 50);
    return ((out['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => DmMessage.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
    await future;
  }
}
