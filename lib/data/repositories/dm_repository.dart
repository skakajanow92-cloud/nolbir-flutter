import 'dart:typed_data';
import 'package:dio/dio.dart';
import '../../core/network/api_client.dart';

class DmRepository {
  final ApiClient _client;
  DmRepository({ApiClient? client}) : _client = client ?? ApiClient.main;

  static const _base = '/api/v1/media/dm';

  Future<Map<String, dynamic>> sendMessage({
    required int recipientUserId,
    String? messageText,
    int threadType = 0,
    String? relatedListingId,
    Uint8List? fileBytes,
    String? fileName,
  }) async {
    final formData = FormData();
    formData.fields.add(MapEntry('recipient_user_id', '$recipientUserId'));
    formData.fields.add(MapEntry('thread_type', '$threadType'));
    if (messageText != null && messageText.isNotEmpty) {
      formData.fields.add(MapEntry('message_text', messageText));
    }
    if (relatedListingId != null) {
      formData.fields.add(MapEntry('related_listing_id', relatedListingId));
    }
    if (fileBytes != null && fileName != null) {
      formData.files.add(
        MapEntry(
          'file',
          MultipartFile.fromBytes(fileBytes, filename: fileName),
        ),
      );
    }
    final response = await _client.post<Map<String, dynamic>>(
      _base,
      data: formData,
    );
    return Map<String, dynamic>.from(response.data!);
  }

  Future<Map<String, dynamic>> listThreads({
    int limit = 20,
    int? threadType,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      _base,
      query: {
        'limit': limit,
        if (threadType != null) 'thread_type': threadType,
      },
    );
    return Map<String, dynamic>.from(response.data!);
  }

  Future<Map<String, dynamic>> listMessages(
    String threadId, {
    int limit = 50,
    String? cursor,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/$threadId/messages',
      query: {'limit': limit, if (cursor != null) 'cursor': cursor},
    );
    return Map<String, dynamic>.from(response.data!);
  }
}
