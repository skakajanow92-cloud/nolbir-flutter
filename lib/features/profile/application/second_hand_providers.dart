import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../data/repositories/second_hand_repository.dart';
import '../../../models/second_hand.dart';

part 'second_hand_providers.g.dart';

@riverpod
SecondHandRepository secondHandRepository(Ref ref) => SecondHandRepository();

@riverpod
class MySecondHandListings extends _$MySecondHandListings {
  @override
  Future<List<SecondHandListing>> build() async {
    final repo = ref.watch(secondHandRepositoryProvider);
    final out = await repo.listMyListings(limit: 50);
    return ((out['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => SecondHandListing.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
    await future;
  }
}