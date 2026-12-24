// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'enum_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(enumRepository)
final enumRepositoryProvider = EnumRepositoryProvider._();

final class EnumRepositoryProvider
    extends $FunctionalProvider<EnumRepository, EnumRepository, EnumRepository>
    with $Provider<EnumRepository> {
  EnumRepositoryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'enumRepositoryProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$enumRepositoryHash();

  @$internal
  @override
  $ProviderElement<EnumRepository> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  EnumRepository create(Ref ref) {
    return enumRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(EnumRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<EnumRepository>(value),
    );
  }
}

String _$enumRepositoryHash() => r'b6224323cf201efa3427adad96637d8d763f944f';

/// Belirli enum'ları çeker. `family` ile parametre alır — ör.
/// `ref.watch(enumsProvider(['currency_code', 'wallet_type']))`
/*@riverpod
Future<Map<String, Map<int, String>>> enums(Ref ref, List<String> names) async {
  final repo = ref.watch(enumRepositoryProvider);
  return repo.fetchEnums(names);
}*/

@ProviderFor(enums)
final enumsProvider = EnumsFamily._();

/// Belirli enum'ları çeker. `family` ile parametre alır — ör.
/// `ref.watch(enumsProvider(['currency_code', 'wallet_type']))`
/*@riverpod
Future<Map<String, Map<int, String>>> enums(Ref ref, List<String> names) async {
  final repo = ref.watch(enumRepositoryProvider);
  return repo.fetchEnums(names);
}*/

final class EnumsProvider
    extends
        $FunctionalProvider<
          AsyncValue<Map<String, Map<int, String>>>,
          Map<String, Map<int, String>>,
          FutureOr<Map<String, Map<int, String>>>
        >
    with
        $FutureModifier<Map<String, Map<int, String>>>,
        $FutureProvider<Map<String, Map<int, String>>> {
  /// Belirli enum'ları çeker. `family` ile parametre alır — ör.
  /// `ref.watch(enumsProvider(['currency_code', 'wallet_type']))`
  /*@riverpod
Future<Map<String, Map<int, String>>> enums(Ref ref, List<String> names) async {
  final repo = ref.watch(enumRepositoryProvider);
  return repo.fetchEnums(names);
}*/
  EnumsProvider._({
    required EnumsFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'enumsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$enumsHash();

  @override
  String toString() {
    return r'enumsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<Map<String, Map<int, String>>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<Map<String, Map<int, String>>> create(Ref ref) {
    final argument = this.argument as String;
    return enums(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is EnumsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$enumsHash() => r'315d88052785e36aa74605d42ac29f93436189d8';

/// Belirli enum'ları çeker. `family` ile parametre alır — ör.
/// `ref.watch(enumsProvider(['currency_code', 'wallet_type']))`
/*@riverpod
Future<Map<String, Map<int, String>>> enums(Ref ref, List<String> names) async {
  final repo = ref.watch(enumRepositoryProvider);
  return repo.fetchEnums(names);
}*/

final class EnumsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<Map<String, Map<int, String>>>,
          String
        > {
  EnumsFamily._()
    : super(
        retry: null,
        name: r'enumsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Belirli enum'ları çeker. `family` ile parametre alır — ör.
  /// `ref.watch(enumsProvider(['currency_code', 'wallet_type']))`
  /*@riverpod
Future<Map<String, Map<int, String>>> enums(Ref ref, List<String> names) async {
  final repo = ref.watch(enumRepositoryProvider);
  return repo.fetchEnums(names);
}*/

  EnumsProvider call(String namesCsv) =>
      EnumsProvider._(argument: namesCsv, from: this);

  @override
  String toString() => r'enumsProvider';
}
