import 'local_store.dart';
import 'storage_boxes.dart';
import '../../models/user_session.dart';

class SessionStore {
  SessionStore._();

  static const _key = 'user_session';

  static Future<void> save(UserSession session) async {
    final store = await LocalStore.open(StorageBoxes.auth);
    await store.write(_key, session.toJson());
  }

  static Future<UserSession?> read() async {
    final store = await LocalStore.open(StorageBoxes.auth);
    final map = store.readMap(_key);
    if (map == null) return null;
    return UserSession.fromJson(map);
  }

  static Future<void> clear() async {
    final store = await LocalStore.open(StorageBoxes.auth);
    await store.delete(_key);
  }
}
