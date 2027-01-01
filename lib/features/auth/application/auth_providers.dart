import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../core/network/api_auth_context.dart';
import '../../../core/session/session_providers.dart';
import '../../../core/storage/secure_token_storage.dart';
import '../../../data/repositories/auth_repository.dart';
import '../../../models/user_session.dart';

part 'auth_providers.g.dart';

/// Hangi `AuthRepository` implementasyonunun kullanılacağı.
@riverpod
AuthRepository authRepository(Ref ref) => DioAuthRepository();

/// Kullanıcının oturum durumu.
@riverpod
class IsUser extends _$IsUser {
  @override
  bool build() {
    _restoreSession();
    return false;
  }

  Future<void> _restoreSession() async {
    final token = await SecureTokenStorage.readToken();
    if (token == null || token.isEmpty) return;
    ApiAuthContext.token = token;
    state = true;
  }

  /// Kayıt adım 1: email'e doğrulama kodu gönderir.
  Future<Map<String, dynamic>> requestRegistrationCode({
    required String email,
  }) {
    return ref
        .read(authRepositoryProvider)
        .requestRegistrationCode(email: email);
  }

  /// Kayıt adım 2: kod + email + password (+ opsiyonel alanlar) ile kayıt.
  Future<void> register({
    required String email,
    required String code,
    required String password,
    String? userName,
    String? fullName,
    String? phoneNo,
    String? birthDate,
    String? gender,
    int? currencyCode,
  }) async {
    final result = await ref
        .read(authRepositoryProvider)
        .register(
          email: email,
          code: code,
          password: password,
          userName: userName,
          fullName: fullName,
          phoneNo: phoneNo,
          birthDate: birthDate,
          gender: gender,
          currencyCode: currencyCode,
        );
    await _applySession(result);
  }

  Future<void> login({
    required String identifier,
    required String password,
  }) async {
    final result = await ref
        .read(authRepositoryProvider)
        .login(identifier: identifier, password: password);
    await _applySession(result);
  }

  Future<void> _applySession(AuthResult result) async {
    await SecureTokenStorage.saveToken(result.token);
    ApiAuthContext.token = result.token;
    if (result.user != null) {
      final session = UserSession.fromAuthUser(result.user!);
      await ref.read(userSessionProvider.notifier).save(session);
    }
    state = true;
  }

  Future<void> logout() async {
    await ref.read(authRepositoryProvider).logout();
    await SecureTokenStorage.clear();
    ApiAuthContext.clear();
     await ref.read(userSessionProvider.notifier).clear();
    state = false;
  }
}
