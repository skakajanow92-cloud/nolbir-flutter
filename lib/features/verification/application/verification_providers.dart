import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../data/repositories/verification_repository.dart';

part 'verification_providers.g.dart';

/// Hangi `VerificationRepository` implementasyonunun kullanılacağı.
/// Gerçek backend'e bağlı (Dio).
@riverpod
VerificationRepository verificationRepository(Ref ref) =>
    DioVerificationRepository();

/// Kullanıcının doğrulama durumunun TEK gerçek kaynağı.
@riverpod
class VerificationStatusNotifier extends _$VerificationStatusNotifier {
  @override
  Future<VerificationStatus> build() {
    return ref.read(verificationRepositoryProvider).fetchStatus();
  }

  VerificationRepository get _repo => ref.read(verificationRepositoryProvider);

  // A2: telefon doğrulama
  Future<void> sendPhoneCode({required String phoneNo}) =>
      _repo.sendPhoneCode(phoneNo: phoneNo);

  Future<void> confirmPhoneCode({required String code}) async {
    final status = await _repo.confirmPhoneCode(code: code);
    state = AsyncData(status);
  }

  // B1: yerli evrak
  Future<void> submitNationalDocument(DocumentUploadPayload payload) async {
    final status = await _repo.submitNationalDocument(payload);
    state = AsyncData(status);
  }

  // B2: uluslararası belge
  Future<void> submitInternationalDocument(
    DocumentUploadPayload payload,
  ) async {
    final status = await _repo.submitInternationalDocument(payload);
    state = AsyncData(status);
  }

  // C1: tam yetki
  Future<void> submitFullAccessRequest({
    required FullAccessRequestType type,
    String? note,
  }) async {
    final status = await _repo.submitFullAccessRequest(type: type, note: note);
    state = AsyncData(status);
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(
      () => ref.read(verificationRepositoryProvider).fetchStatus(),
    );
  }
}
