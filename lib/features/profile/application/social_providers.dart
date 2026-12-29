import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../data/repositories/social_repository.dart';
import '../../../models/engagement.dart';

part 'social_providers.g.dart';

@riverpod
SocialRepository socialRepository(Ref ref) => SocialRepository();

/// Kullanıcı keşfi — dialog açıldığında tetiklenir.
@riverpod
Future<List<DiscoverUser>> discoverUsers(Ref ref) {
  return ref.watch(socialRepositoryProvider).discoverUsers(limit: 20);
}