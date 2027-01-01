import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../models/user_session.dart';
import '../storage/session_store.dart';

part 'session_providers.g.dart';

@Riverpod(keepAlive: true)
class UserSessionNotifier extends _$UserSessionNotifier {
  @override
  Future<UserSession?> build() => SessionStore.read();

  Future<void> save(UserSession session) async {
    await SessionStore.save(session);
    state = AsyncData(session);
  }

  Future<void> clear() async {
    await SessionStore.clear();
    state = const AsyncData(null);
  }
}

@riverpod
int currentUserId(Ref ref) {
  final session = ref.watch(userSessionProvider).value;
  return session?.userId ?? 0;
}

@riverpod
String currentUserEmail(Ref ref) {
  final session = ref.watch(userSessionProvider).value;
  return session?.email ?? '';
}

@riverpod
bool currentUserIsActive(Ref ref) {
  final session = ref.watch(userSessionProvider).value;
  return session?.isActive ?? false;
}

@riverpod
bool currentUserIsPrivate(Ref ref) {
  final session = ref.watch(userSessionProvider).value;
  return session?.isPrivate ?? false;
}