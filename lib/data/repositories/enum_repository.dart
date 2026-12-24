import '../../core/network/api_client.dart';

/// Backend'in `/api/v1/enums` endpoint'inden enum haritalarını çeker.
/// Sonuç: { "currency_code": { 3: "TRY", 1: "USD", ... }, ... }
class EnumRepository {
  final ApiClient _client;
  EnumRepository({ApiClient? client}) : _client = client ?? ApiClient.main;

  Future<Map<String, Map<int, String>>> fetchEnums(
    List<String> names, {
    List<String>? columns,
  }) async {
    final response = await _client.post<Map<String, dynamic>>(
      '/api/v1/enums',
      data: {
        'enums': names,
        if (columns != null && columns.isNotEmpty) 'columns': columns,
      },
    );
    final data = response.data!;
    final enumsRaw = (data['enums'] as Map?) ?? const {};
    final result = <String, Map<int, String>>{};
    for (final entry in enumsRaw.entries) {
      final enumName = entry.key as String;
      final map = <int, String>{};
      if (entry.value is Map) {
        for (final kv in (entry.value as Map).entries) {
          final code = int.tryParse(kv.key.toString());
          if (code != null) {
            map[code] = kv.value.toString();
          }
        }
      }
      result[enumName] = map;
    }
    return result;
  }

  /// Keşif: backend'de hangi enum'lar var?
  Future<List<String>> listAvailableEnums() async {
    final response = await _client.get<Map<String, dynamic>>('/api/v1/enums');
    final data = response.data!;
    final avail = (data['available'] as List?) ?? const [];
    return avail.map((e) => e.toString()).toList();
  }
}