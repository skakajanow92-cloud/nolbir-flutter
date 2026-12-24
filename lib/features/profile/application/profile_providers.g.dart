// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'profile_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(profileRepository)
final profileRepositoryProvider = ProfileRepositoryProvider._();

final class ProfileRepositoryProvider
    extends
        $FunctionalProvider<
          ProfileRepository,
          ProfileRepository,
          ProfileRepository
        >
    with $Provider<ProfileRepository> {
  ProfileRepositoryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'profileRepositoryProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$profileRepositoryHash();

  @$internal
  @override
  $ProviderElement<ProfileRepository> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ProfileRepository create(Ref ref) {
    return profileRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ProfileRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ProfileRepository>(value),
    );
  }
}

String _$profileRepositoryHash() => r'9b1c705ae2a333d30af45ddea2a458e5736d4b8f';

@ProviderFor(ProfileFeed)
final profileFeedProvider = ProfileFeedProvider._();

final class ProfileFeedProvider
    extends $AsyncNotifierProvider<ProfileFeed, List<FeedCard>> {
  ProfileFeedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'profileFeedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$profileFeedHash();

  @$internal
  @override
  ProfileFeed create() => ProfileFeed();
}

String _$profileFeedHash() => r'f130854015434913fecee4ca875eda1577cba100';

abstract class _$ProfileFeed extends $AsyncNotifier<List<FeedCard>> {
  FutureOr<List<FeedCard>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<List<FeedCard>>, List<FeedCard>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<List<FeedCard>>, List<FeedCard>>,
              AsyncValue<List<FeedCard>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
