// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'second_hand_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(secondHandRepository)
final secondHandRepositoryProvider = SecondHandRepositoryProvider._();

final class SecondHandRepositoryProvider
    extends
        $FunctionalProvider<
          SecondHandRepository,
          SecondHandRepository,
          SecondHandRepository
        >
    with $Provider<SecondHandRepository> {
  SecondHandRepositoryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'secondHandRepositoryProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$secondHandRepositoryHash();

  @$internal
  @override
  $ProviderElement<SecondHandRepository> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  SecondHandRepository create(Ref ref) {
    return secondHandRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SecondHandRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SecondHandRepository>(value),
    );
  }
}

String _$secondHandRepositoryHash() =>
    r'691ebf46654599cabe279ccf0a03a9fa9b42dcbd';

@ProviderFor(MySecondHandListings)
final mySecondHandListingsProvider = MySecondHandListingsProvider._();

final class MySecondHandListingsProvider
    extends
        $AsyncNotifierProvider<MySecondHandListings, List<SecondHandListing>> {
  MySecondHandListingsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'mySecondHandListingsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$mySecondHandListingsHash();

  @$internal
  @override
  MySecondHandListings create() => MySecondHandListings();
}

String _$mySecondHandListingsHash() =>
    r'e962d1ec55044e5889c30fdceb760c994deb274f';

abstract class _$MySecondHandListings
    extends $AsyncNotifier<List<SecondHandListing>> {
  FutureOr<List<SecondHandListing>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<
              AsyncValue<List<SecondHandListing>>,
              List<SecondHandListing>
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<List<SecondHandListing>>,
                List<SecondHandListing>
              >,
              AsyncValue<List<SecondHandListing>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
