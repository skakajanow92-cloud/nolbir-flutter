import 'package:dio/dio.dart';

/// `ApiClient`'ın fırlattığı, kullanıcıya gösterilebilir okunur mesaj
/// taşıyan hata. Repository/provider katmanı artık Dio'nun kendi hata
/// tipleriyle değil bu tek sınıfla uğraşır.
///
/// Backend standart hata formatı:
///   { success:false, statusCode, message, data:null, error:{ code, details } }
/// `code` alanı backend'in hata kodunu (INVALID_CREDENTIALS, EMAIL_TAKEN,
/// A1_REQUIRED vb.) taşır — UI bunu ayırt etmek isterse kullanabilir.
class ApiException implements Exception {
  final String message;
  final int? statusCode;
  final String? code;
  final dynamic data;

  const ApiException(this.message, {this.statusCode, this.code, this.data});

  factory ApiException.fromDio(DioException error) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return const ApiException("Sunucuya bağlanılamadı (zaman aşımı).");
      case DioExceptionType.badResponse:
        final body = error.response?.data;
        String? code;
        String? msg;
        if (body is Map) {
          final err = body['error'];
          if (err is Map) {
            code = err['code'] as String?;
            final details = err['details'];
            if (details is Map && details['message'] is String) {
              msg = details['message'] as String;
            }
          }
          if (msg == null && body['message'] is String) {
            msg = body['message'] as String;
          }
        }
        return ApiException(
          msg ?? "Sunucu hatası: ${error.response?.statusCode}",
          statusCode: error.response?.statusCode,
          code: code,
          data: body,
        );
      case DioExceptionType.connectionError:
        return const ApiException("İnternet bağlantınızı kontrol edin.");
      case DioExceptionType.cancel:
        return const ApiException("İstek iptal edildi.");
      default:
        return const ApiException("Beklenmedik bir hata oluştu.");
    }
  }

  @override
  String toString() => message;
}