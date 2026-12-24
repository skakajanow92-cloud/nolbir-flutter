import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../data/repositories/enum_repository.dart';

part 'enum_providers.g.dart';

@riverpod
EnumRepository enumRepository(Ref ref) => EnumRepository();

/// Belirli enum'ları çeker. `family` ile parametre alır — ör.
/// `ref.watch(enumsProvider(['currency_code', 'wallet_type']))`
/*@riverpod
Future<Map<String, Map<int, String>>> enums(Ref ref, List<String> names) async {
  final repo = ref.watch(enumRepositoryProvider);
  return repo.fetchEnums(names);
}*/

@riverpod
Future<Map<String, Map<int, String>>> enums(Ref ref, String namesCsv) async {
  final names = namesCsv.split(',').where((s) => s.isNotEmpty).toList();
  return ref.watch(enumRepositoryProvider).fetchEnums(names);
}
