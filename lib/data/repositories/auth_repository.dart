import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';

/// Bir giriş/kayıt isteğinin başarılı sonucu.
///
/// Backend `register`/`login` cevabı (unwrap sonrası):
///   { user: {...}, token: "...", session: {...} }
/// `user` artık kapsamlı profildir (buildProfileResponse çıktısı).
class AuthResult {
  final String token;
  final Map<String, dynamic>? user;
  final Map<String, dynamic>? session;

  const AuthResult({required this.token, this.user, this.session});

  factory AuthResult.fromJson(Map<String, dynamic> json) {
    return AuthResult(
      token: json['token'] as String,
      user: json['user'] is Map
          ? Map<String, dynamic>.from(json['user'] as Map)
          : null,
      session: json['session'] is Map
          ? Map<String, dynamic>.from(json['session'] as Map)
          : null,
    );
  }
}

/// Kimlik doğrulama veri kaynağı sözleşmesi.
abstract class AuthRepository {
  Future<AuthResult> login({
    required String identifier,
    required String password,
  });

  /// Kayıt adım 1: email'e 6 haneli doğrulama kodu gönderir.
  /// Dönüş: { sent: true, email: "...", code?: "123456" (dev) }
  Future<Map<String, dynamic>> requestRegistrationCode({required String email});

  /// Kayıt adım 2: kod + email + password (+ opsiyonel alanlar) ile kayıt.
  Future<AuthResult> register({
    required String email,
    required String code,
    required String password,
    String? userName,
    String? fullName,
    String? phoneNo,
    String? birthDate,
    String? gender,
    int? currencyCode,
  });

  Future<void> logout();
}

class MockAuthRepository implements AuthRepository {
  @override
  Future<AuthResult> login({
    required String identifier,
    required String password,
  }) async {
    await Future.delayed(const Duration(milliseconds: 400));
    if (identifier.trim().isEmpty || password.isEmpty) {
      throw const ApiException("Kimlik veya şifre boş olamaz");
    }
    return AuthResult(
      token: "mock_token_${identifier.hashCode}",
      user: {"email": identifier},
      session: {"id": "mock_session_${identifier.hashCode}"},
    );
  }

  @override
  Future<Map<String, dynamic>> requestRegistrationCode({
    required String email,
  }) async {
    await Future.delayed(const Duration(milliseconds: 300));
    return {"sent": true, "email": email, "code": "123456"};
  }

  @override
  Future<AuthResult> register({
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
    await Future.delayed(const Duration(milliseconds: 400));
    return AuthResult(
      token: "mock_token_${email.hashCode}",
      user: {"email": email},
      session: {"id": "mock_session_${email.hashCode}"},
    );
  }

  @override
  Future<void> logout() async {
    await Future.delayed(const Duration(milliseconds: 100));
  }
}

/// Gerçek backend'e bağlı implementasyon.
///
/// Backend route'ları `/api/v1/auth/...` tam path ile tanımlı.
/// Response zarfı `ApiClient` interceptor'ında unwrap edilir — buraya
/// doğrudan `data` içeriği gelir.
class DioAuthRepository implements AuthRepository {
  final ApiClient _client;

  DioAuthRepository({ApiClient? client}) : _client = client ?? ApiClient.main;

  static const _base = "/api/v1/auth";

  @override
  Future<AuthResult> login({
    required String identifier,
    required String password,
  }) async {
    final response = await _client.post<Map<String, dynamic>>(
      "$_base/login",
      data: {"identifier": identifier, "password": password},
    );
    return AuthResult.fromJson(response.data!);
  }

  @override
  Future<Map<String, dynamic>> requestRegistrationCode({
    required String email,
  }) async {
    final response = await _client.post<Map<String, dynamic>>(
      "$_base/register/request-code",
      data: {"email": email},
    );
    return response.data!;
  }

  @override
  Future<AuthResult> register({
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
    final response = await _client.post<Map<String, dynamic>>(
      "$_base/register",
      data: {
        "email": email,
        "code": code,
        "password": password,
        // ignore: use_null_aware_elements
        if (userName != null) "user_name": userName,
        // ignore: use_null_aware_elements
        if (fullName != null) "full_name": fullName,
        // ignore: use_null_aware_elements
        if (phoneNo != null) "phone_no": phoneNo,
        if (birthDate != null) "birth_date": birthDate,
        if (gender != null) "gender": gender,
        if (currencyCode != null) "currency_code": currencyCode,
      },
    );
    return AuthResult.fromJson(response.data!);
  }

  @override
  Future<void> logout() async {
    try {
      await _client.post("$_base/logout");
    } on ApiException {
      // Sunucu tarafı logout başarısız olsa da yerel oturum temizliği
      // (token silme) devam etmeli — bu yüzden burada hatayı yutuyoruz.
    }
  }
}
