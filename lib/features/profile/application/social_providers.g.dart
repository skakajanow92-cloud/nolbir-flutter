// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'social_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(socialRepository)
final socialRepositoryProvider = SocialRepositoryProvider._();

final class SocialRepositoryProvider
    extends
        $FunctionalProvider<
          SocialRepository,
          SocialRepository,
          SocialRepository
        >
    with $Provider<SocialRepository> {
  SocialRepositoryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'socialRepositoryProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$socialRepositoryHash();

  @$internal
  @override
  $ProviderElement<SocialRepository> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SocialRepository create(Ref ref) {
    return socialRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SocialRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SocialRepository>(value),
    );
  }
}

String _$socialRepositoryHash() => r'65582ff92e381f034f4ac9892315123d4eb621e3';

/// Kullanıcı keşfi — dialog açıldığında tetiklenir.

@ProviderFor(discoverUsers)
final discoverUsersProvider = DiscoverUsersProvider._();

/// Kullanıcı keşfi — dialog açıldığında tetiklenir.

final class DiscoverUsersProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<DiscoverUser>>,
          List<DiscoverUser>,
          FutureOr<List<DiscoverUser>>
        >
    with
        $FutureModifier<List<DiscoverUser>>,
        $FutureProvider<List<DiscoverUser>> {
  /// Kullanıcı keşfi — dialog açıldığında tetiklenir.
  DiscoverUsersProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'discoverUsersProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$discoverUsersHash();

  @$internal
  @override
  $FutureProviderElement<List<DiscoverUser>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<DiscoverUser>> create(Ref ref) {
    return discoverUsers(ref);
  }
}

String _$discoverUsersHash() => r'5a61281d658dcdb03cfaf0376becfec388f720b1';
