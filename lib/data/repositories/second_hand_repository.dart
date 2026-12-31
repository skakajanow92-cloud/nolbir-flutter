import 'dart:typed_data';
import 'package:dio/dio.dart';
import '../../core/network/api_client.dart';

class SecondHandRepository {
  final ApiClient _client;
  SecondHandRepository({ApiClient? client}) : _client = client ?? ApiClient.main;

  static const _base = '/api/v1/media/second-hand-listings';

  Future<Map<String, dynamic>> createListing({
    required String title,
    required int categoryCode,
    required int countryCode,
    required String price,
    required int currency,
    int itemCondition = 1,
    String? description,
    String? city,
    double? lat,
    double? lng,
    required List<Uint8List> imageBytes,
    required List<String> imageNames,
    Uint8List? videoBytes,
    String? videoName,
  }) async {
    final formData = FormData();
    formData.fields.add(MapEntry('title', title));
    formData.fields.add(MapEntry('category_code', '$categoryCode'));
    formData.fields.add(MapEntry('country_code', '$countryCode'));
    formData.fields.add(MapEntry('price', price));
    formData.fields.add(MapEntry('currency', '$currency'));
    formData.fields.add(MapEntry('item_condition', '$itemCondition'));
    if (description != null) formData.fields.add(MapEntry('description', description));
    if (city != null) formData.fields.add(MapEntry('location_city', city));
    if (lat != null) formData.fields.add(MapEntry('location_lat', '$lat'));
    if (lng != null) formData.fields.add(MapEntry('location_lng', '$lng'));
    for (int i = 0; i < imageBytes.length; i++) {
      formData.files.add(MapEntry('images', MultipartFile.fromBytes(imageBytes[i], filename: imageNames[i])));
    }
    if (videoBytes != null && videoName != null) {
      formData.files.add(MapEntry('video', MultipartFile.fromBytes(videoBytes, filename: videoName)));
    }
    final response = await _client.post<Map<String, dynamic>>(_base, data: formData);
    return Map<String, dynamic>.from(response.data!);
  }

  Future<Map<String, dynamic>> listListings({
    int? categoryCode, int? countryCode, String? city,
    String? minPrice, String? maxPrice, int? currency,
    int? itemCondition, String? q, String sort = 'newest',
    int limit = 20, String? cursor,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      _base,
      query: {
        'limit': limit,
        'cursor': ?cursor,
        'category_code': ?categoryCode,
        'country_code': ?countryCode,
        'city': ?city,
        'min_price': ?minPrice,
        'max_price': ?maxPrice,
        'currency': ?currency,
        'item_condition': ?itemCondition,
        'q': ?q,
        'sort': sort,
      },
    );
    return Map<String, dynamic>.from(response.data!);
  }

  Future<Map<String, dynamic>> listMyListings({int limit = 20, String? cursor}) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/mine',
      query: {'limit': limit, 'cursor': ?cursor},
    );
    return Map<String, dynamic>.from(response.data!);
  }

  Future<Map<String, dynamic>> getListing(String listingId) async {
    final response = await _client.get<Map<String, dynamic>>('$_base/$listingId');
    return Map<String, dynamic>.from(response.data!);
  }

  Future<Map<String, dynamic>> updateListing(String listingId, Map<String, dynamic> fields) async {
    final response = await _client.patch<Map<String, dynamic>>('$_base/$listingId', data: fields);
    return Map<String, dynamic>.from(response.data!);
  }

  Future<void> deleteListing(String listingId) async {
    await _client.delete('$_base/$listingId', data: {});
  }
}