// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'verification_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Hangi `VerificationRepository` implementasyonunun kullanılacağı.
/// Gerçek backend'e bağlı (Dio).

@ProviderFor(verificationRepository)
final verificationRepositoryProvider = VerificationRepositoryProvider._();

/// Hangi `VerificationRepository` implementasyonunun kullanılacağı.
/// Gerçek backend'e bağlı (Dio).

final class VerificationRepositoryProvider
    extends
        $FunctionalProvider<
          VerificationRepository,
          VerificationRepository,
          VerificationRepository
        >
    with $Provider<VerificationRepository> {
  /// Hangi `VerificationRepository` implementasyonunun kullanılacağı.
  /// Gerçek backend'e bağlı (Dio).
  VerificationRepositoryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'verificationRepositoryProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$verificationRepositoryHash();

  @$internal
  @override
  $ProviderElement<VerificationRepository> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  VerificationRepository create(Ref ref) {
    return verificationRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(VerificationRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<VerificationRepository>(value),
    );
  }
}

String _$verificationRepositoryHash() =>
    r'274b364648d31c16cc492c32dc18ef1ec15d1e8c';

/// Kullanıcının doğrulama durumunun TEK gerçek kaynağı.

@ProviderFor(VerificationStatusNotifier)
final verificationStatusProvider = VerificationStatusNotifierProvider._();

/// Kullanıcının doğrulama durumunun TEK gerçek kaynağı.
final class VerificationStatusNotifierProvider
    extends
        $AsyncNotifierProvider<VerificationStatusNotifier, VerificationStatus> {
  /// Kullanıcının doğrulama durumunun TEK gerçek kaynağı.
  VerificationStatusNotifierProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'verificationStatusProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$verificationStatusNotifierHash();

  @$internal
  @override
  VerificationStatusNotifier create() => VerificationStatusNotifier();
}

String _$verificationStatusNotifierHash() =>
    r'0b57c484e6f8e1646c13c2e47ab092993c63abe0';

/// Kullanıcının doğrulama durumunun TEK gerçek kaynağı.

abstract class _$VerificationStatusNotifier
    extends $AsyncNotifier<VerificationStatus> {
  FutureOr<VerificationStatus> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<VerificationStatus>, VerificationStatus>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<VerificationStatus>, VerificationStatus>,
              AsyncValue<VerificationStatus>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
