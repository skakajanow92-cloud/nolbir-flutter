// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'dm_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(dmRepository)
final dmRepositoryProvider = DmRepositoryProvider._();

final class DmRepositoryProvider
    extends $FunctionalProvider<DmRepository, DmRepository, DmRepository>
    with $Provider<DmRepository> {
  DmRepositoryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dmRepositoryProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dmRepositoryHash();

  @$internal
  @override
  $ProviderElement<DmRepository> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DmRepository create(Ref ref) {
    return dmRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DmRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DmRepository>(value),
    );
  }
}

String _$dmRepositoryHash() => r'c75c0d651aeac2ebad939f134a19964712844b1d';

@ProviderFor(DmThreads)
final dmThreadsProvider = DmThreadsProvider._();

final class DmThreadsProvider
    extends $AsyncNotifierProvider<DmThreads, List<DmThread>> {
  DmThreadsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dmThreadsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dmThreadsHash();

  @$internal
  @override
  DmThreads create() => DmThreads();
}

String _$dmThreadsHash() => r'fc6c68ec6a85407fe3388acd94a6da9f2b7f5380';

abstract class _$DmThreads extends $AsyncNotifier<List<DmThread>> {
  FutureOr<List<DmThread>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<List<DmThread>>, List<DmThread>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<List<DmThread>>, List<DmThread>>,
              AsyncValue<List<DmThread>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(DmMessages)
final dmMessagesProvider = DmMessagesFamily._();

final class DmMessagesProvider
    extends $AsyncNotifierProvider<DmMessages, List<DmMessage>> {
  DmMessagesProvider._({
    required DmMessagesFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'dmMessagesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$dmMessagesHash();

  @override
  String toString() {
    return r'dmMessagesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  DmMessages create() => DmMessages();

  @override
  bool operator ==(Object other) {
    return other is DmMessagesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$dmMessagesHash() => r'bad3e35412c7a9ade3f2a550f346e61a0f3567f5';

final class DmMessagesFamily extends $Family
    with
        $ClassFamilyOverride<
          DmMessages,
          AsyncValue<List<DmMessage>>,
          List<DmMessage>,
          FutureOr<List<DmMessage>>,
          String
        > {
  DmMessagesFamily._()
    : super(
        retry: null,
        name: r'dmMessagesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  DmMessagesProvider call(String threadId) =>
      DmMessagesProvider._(argument: threadId, from: this);

  @override
  String toString() => r'dmMessagesProvider';
}

abstract class _$DmMessages extends $AsyncNotifier<List<DmMessage>> {
  late final _$args = ref.$arg as String;
  String get threadId => _$args;

  FutureOr<List<DmMessage>> build(String threadId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<List<DmMessage>>, List<DmMessage>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<List<DmMessage>>, List<DmMessage>>,
              AsyncValue<List<DmMessage>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}
