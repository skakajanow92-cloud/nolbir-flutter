// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'auth_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Hangi `AuthRepository` implementasyonunun kullanılacağı.

@ProviderFor(authRepository)
final authRepositoryProvider = AuthRepositoryProvider._();

/// Hangi `AuthRepository` implementasyonunun kullanılacağı.

final class AuthRepositoryProvider
    extends $FunctionalProvider<AuthRepository, AuthRepository, AuthRepository>
    with $Provider<AuthRepository> {
  /// Hangi `AuthRepository` implementasyonunun kullanılacağı.
  AuthRepositoryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'authRepositoryProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$authRepositoryHash();

  @$internal
  @override
  $ProviderElement<AuthRepository> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  AuthRepository create(Ref ref) {
    return authRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AuthRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AuthRepository>(value),
    );
  }
}

String _$authRepositoryHash() => r'236fa4029fdfa3f73835a73d1f8e8efb8fbbc838';

/// Kullanıcının oturum durumu.

@ProviderFor(IsUser)
final isUserProvider = IsUserProvider._();

/// Kullanıcının oturum durumu.
final class IsUserProvider extends $NotifierProvider<IsUser, bool> {
  /// Kullanıcının oturum durumu.
  IsUserProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'isUserProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$isUserHash();

  @$internal
  @override
  IsUser create() => IsUser();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$isUserHash() => r'bfff4912d4e24068af0a7f5bb6491d72850c2771';

/// Kullanıcının oturum durumu.

abstract class _$IsUser extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
