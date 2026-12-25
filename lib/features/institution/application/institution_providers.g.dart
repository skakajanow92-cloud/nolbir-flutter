// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'institution_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(institutionRepository)
final institutionRepositoryProvider = InstitutionRepositoryProvider._();

final class InstitutionRepositoryProvider
    extends
        $FunctionalProvider<
          InstitutionRepository,
          InstitutionRepository,
          InstitutionRepository
        >
    with $Provider<InstitutionRepository> {
  InstitutionRepositoryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'institutionRepositoryProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$institutionRepositoryHash();

  @$internal
  @override
  $ProviderElement<InstitutionRepository> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  InstitutionRepository create(Ref ref) {
    return institutionRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(InstitutionRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<InstitutionRepository>(value),
    );
  }
}

String _$institutionRepositoryHash() =>
    r'ecd4f630b30098dc1c7d343518a165ea809632ea';

@ProviderFor(InstitutionFormationDraft)
final institutionFormationDraftProvider = InstitutionFormationDraftProvider._();

final class InstitutionFormationDraftProvider
    extends
        $NotifierProvider<
          InstitutionFormationDraft,
          InstitutionFormationDraftState
        > {
  InstitutionFormationDraftProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'institutionFormationDraftProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$institutionFormationDraftHash();

  @$internal
  @override
  InstitutionFormationDraft create() => InstitutionFormationDraft();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(InstitutionFormationDraftState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<InstitutionFormationDraftState>(
        value,
      ),
    );
  }
}

String _$institutionFormationDraftHash() =>
    r'c1d0d74e71c10091df0eee3e40011435e238b978';

abstract class _$InstitutionFormationDraft
    extends $Notifier<InstitutionFormationDraftState> {
  InstitutionFormationDraftState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<
              InstitutionFormationDraftState,
              InstitutionFormationDraftState
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                InstitutionFormationDraftState,
                InstitutionFormationDraftState
              >,
              InstitutionFormationDraftState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Kullanıcının kendi kurum başvuruları.

@ProviderFor(myFormationApplications)
final myFormationApplicationsProvider = MyFormationApplicationsProvider._();

/// Kullanıcının kendi kurum başvuruları.

final class MyFormationApplicationsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<InstitutionFormationApplication>>,
          List<InstitutionFormationApplication>,
          FutureOr<List<InstitutionFormationApplication>>
        >
    with
        $FutureModifier<List<InstitutionFormationApplication>>,
        $FutureProvider<List<InstitutionFormationApplication>> {
  /// Kullanıcının kendi kurum başvuruları.
  MyFormationApplicationsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'myFormationApplicationsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$myFormationApplicationsHash();

  @$internal
  @override
  $FutureProviderElement<List<InstitutionFormationApplication>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<InstitutionFormationApplication>> create(Ref ref) {
    return myFormationApplications(ref);
  }
}

String _$myFormationApplicationsHash() =>
    r'1eaa88d5563ed25f17be4e7ebafa82d95ac5a793';

/// Kurum arama — query family.

@ProviderFor(institutionSearch)
final institutionSearchProvider = InstitutionSearchFamily._();

/// Kurum arama — query family.

final class InstitutionSearchProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<InstitutionSummary>>,
          List<InstitutionSummary>,
          FutureOr<List<InstitutionSummary>>
        >
    with
        $FutureModifier<List<InstitutionSummary>>,
        $FutureProvider<List<InstitutionSummary>> {
  /// Kurum arama — query family.
  InstitutionSearchProvider._({
    required InstitutionSearchFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'institutionSearchProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$institutionSearchHash();

  @override
  String toString() {
    return r'institutionSearchProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<InstitutionSummary>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<InstitutionSummary>> create(Ref ref) {
    final argument = this.argument as String;
    return institutionSearch(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is InstitutionSearchProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$institutionSearchHash() => r'74c2f1b31703faebfdf83f7b590bc42e3dbb2d8d';

/// Kurum arama — query family.

final class InstitutionSearchFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<List<InstitutionSummary>>, String> {
  InstitutionSearchFamily._()
    : super(
        retry: null,
        name: r'institutionSearchProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Kurum arama — query family.

  InstitutionSearchProvider call(String q) =>
      InstitutionSearchProvider._(argument: q, from: this);

  @override
  String toString() => r'institutionSearchProvider';
}
