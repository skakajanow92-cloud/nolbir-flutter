// data/repositories/social_repository.dart
import 'dart:typed_data';
import 'package:cross_file/cross_file.dart';
import 'package:dio/dio.dart';
import '../../core/network/api_client.dart';
import '../../models/engagement.dart';

/// Sosyal etkileşim: keşif, takip, paylaşım (post/reel/story).
class SocialRepository {
  final ApiClient _client;
  SocialRepository({ApiClient? client}) : _client = client ?? ApiClient.main;

  static const _base = '/api/v1/media';

  // ============================================================
  // KULLANICI KEŞFİ
  // ============================================================
  Future<List<DiscoverUser>> discoverUsers({int limit = 20}) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/users/discover',
      query: {'limit': limit},
    );
    final items = (response.data!['items'] as List?) ?? const [];
    return items
        .whereType<Map>()
        .map((m) => DiscoverUser.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  // ============================================================
  // TAKİP
  // ============================================================
  Future<void> followUser(int userId) async {
    await _client.post('$_base/follow/$userId', data: {});
  }

  Future<void> unfollowUser(int userId) async {
    await _client.delete('$_base/follow/$userId', data: {});
  }

  // ============================================================
  // PAYLAŞIM
  // ============================================================

  /// Dosyayı belleğe tümden almadan, akış olarak yükler.
  Future<MultipartFile> _part(XFile file, String name) async =>
      MultipartFile.fromStream(
        () => file.openRead(),
        await file.length(),
        filename: name,
      );

  /// Post paylaşımı — birden fazla fotoğraf.
  Future<Map<String, dynamic>> createPost({
    required List<XFile> images,
    required List<String> fileNames,
    String? caption,
    int visibility = 0,
  }) async {
    final formData = FormData();
    formData.fields.add(MapEntry('caption', caption ?? ''));
    formData.fields.add(MapEntry('visibility', '$visibility'));
    for (int i = 0; i < images.length; i++) {
      formData.files.add(
        MapEntry('images', await _part(images[i], fileNames[i])),
      );
    }
    final response = await _client.post<Map<String, dynamic>>(
      '$_base/posts',
      data: formData,
    );
    return response.data!;
  }

  /// Reel paylaşımı — tek video.
  Future<Map<String, dynamic>> createReel({
    required XFile video,
    required String fileName,
    String? caption,
    int visibility = 0,
  }) async {
    final formData = FormData();
    formData.fields.add(MapEntry('caption', caption ?? ''));
    formData.fields.add(MapEntry('visibility', '$visibility'));
    formData.files.add(MapEntry('video', await _part(video, fileName)));
    final response = await _client.post<Map<String, dynamic>>(
      '$_base/reels',
      data: formData,
    );
    return response.data!;
  }

  /// Story paylaşımı — tek medya (fotoğraf veya video).
  Future<Map<String, dynamic>> createStory({
    required XFile media,
    required String fileName,
    String? caption,
  }) async {
    final formData = FormData();
    formData.fields.add(MapEntry('caption', caption ?? ''));
    formData.files.add(MapEntry('media', await _part(media, fileName)));
    final response = await _client.post<Map<String, dynamic>>(
      '$_base/stories',
      data: formData,
    );
    return response.data!;
  }

  // ============================================================
  // FRIENDSHIP
  // ============================================================
  Future<Map<String, dynamic>> getSwipeCandidates({
    int limit = 20,
    String? cursor,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/friends/swipe-candidates',
      query: {'limit': limit, 'cursor': ?cursor},
    );
    return Map<String, dynamic>.from(response.data!);
  }

  Future<Map<String, dynamic>> swipeUser({
    required int targetUserId,
    required int action,
  }) async {
    final response = await _client.post<Map<String, dynamic>>(
      '$_base/friends/swipe',
      data: {'target_user_id': targetUserId, 'action': action},
    );
    return Map<String, dynamic>.from(response.data!);
  }

  Future<List<Map<String, dynamic>>> listFriends({
    int limit = 20,
    String? cursor,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/friends',
      query: {'limit': limit, 'cursor': ?cursor},
    );
    return ((response.data!['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  }

  Future<void> unfriendUser(int friendUserId) async {
    await _client.delete('$_base/friends/$friendUserId', data: {});
  }

  // ============================================================
  // GALLERY
  // ============================================================
  Future<Map<String, dynamic>> getGallery({int? userId}) async {
    final response = await _client.get<Map<String, dynamic>>(
      userId != null ? '$_base/gallery/$userId' : '$_base/gallery',
    );
    return Map<String, dynamic>.from(response.data!);
  }

  Future<Map<String, dynamic>> addGalleryPhoto({
    required Uint8List photoBytes,
    required String fileName,
    String? caption,
  }) async {
    final formData = FormData();
    formData.fields.add(MapEntry('caption', caption ?? ''));
    formData.files.add(
      MapEntry(
        'photo',
        MultipartFile.fromBytes(photoBytes, filename: fileName),
      ),
    );
    final response = await _client.post<Map<String, dynamic>>(
      '$_base/gallery',
      data: formData,
    );
    return Map<String, dynamic>.from(response.data!);
  }

  Future<void> removeGalleryPhoto(String galleryPhotoId) async {
    await _client.delete('$_base/gallery/$galleryPhotoId', data: {});
  }

  Future<void> setPrimaryGalleryPhoto(String galleryPhotoId) async {
    await _client.post('$_base/gallery/$galleryPhotoId/primary', data: {});
  }

  // ============================================================
  // PROFILE EXTRA
  // ============================================================
  Future<Map<String, dynamic>> updateProfileExtra(
    Map<String, dynamic> fields,
  ) async {
    final response = await _client.patch<Map<String, dynamic>>(
      '/api/v1/auth/profile/extra',
      data: fields,
    );
    return Map<String, dynamic>.from(response.data!);
  }

  // ============================================================
  // CHANNELS
  // ============================================================
  Future<List<Map<String, dynamic>>> listMySubscriptions({
    int limit = 20,
    String? cursor,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/subscriptions',
      query: {'limit': limit, 'cursor': ?cursor},
    );
    return ((response.data!['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  }

  Future<Map<String, dynamic>> getVideoFeed({
    int limit = 20,
    String? cursor,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/videos/feed',
      query: {'limit': limit, 'cursor': ?cursor},
    );
    return Map<String, dynamic>.from(response.data!);
  }

  Future<Map<String, dynamic>> listChannelVideos(
    String channelId, {
    int limit = 20,
    String? cursor,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/channels/$channelId/videos',
      query: {'limit': limit, 'cursor': ?cursor},
    );
    return Map<String, dynamic>.from(response.data!);
  }

  Future<Map<String, dynamic>> createChannel({
    required String channelName,
    required String channelHandle,
    String? description,
  }) async {
    final response = await _client.post<Map<String, dynamic>>(
      '$_base/channels',
      data: {
        'channel_name': channelName,
        'channel_handle': channelHandle,
        'description': ?description,
      },
    );
    return Map<String, dynamic>.from(response.data!);
  }

  Future<Map<String, dynamic>> uploadChannelVideo({
    required String channelId,
    required Uint8List videoBytes,
    required String fileName,
    String? title,
    String? description,
    Uint8List? thumbnailBytes,
    String? thumbnailFileName,
  }) async {
    final formData = FormData();
    formData.fields.add(MapEntry('title', title ?? ''));
    formData.fields.add(MapEntry('description', description ?? ''));
    formData.files.add(
      MapEntry(
        'video',
        MultipartFile.fromBytes(videoBytes, filename: fileName),
      ),
    );
    if (thumbnailBytes != null && thumbnailFileName != null) {
      formData.files.add(
        MapEntry(
          'thumbnail',
          MultipartFile.fromBytes(thumbnailBytes, filename: thumbnailFileName),
        ),
      );
    }
    final response = await _client.post<Map<String, dynamic>>(
      '$_base/channels/$channelId/videos',
      data: formData,
    );
    return Map<String, dynamic>.from(response.data!);
  }

  // ============================================================
  // CHANNEL PLAYLISTS
  // ============================================================
  Future<Map<String, dynamic>> createPlaylist({
    required String channelId,
    required String playlistName,
    String? description,
    int visibility = 0,
  }) async {
    final response = await _client.post<Map<String, dynamic>>(
      '$_base/channels/$channelId/playlists',
      data: {
        'playlist_name': playlistName,
        'description': ?description,
        'visibility': visibility,
      },
    );
    return Map<String, dynamic>.from(response.data!);
  }

  Future<List<Map<String, dynamic>>> listChannelPlaylists(
    String channelId,
  ) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/channels/$channelId/playlists',
    );
    return ((response.data!['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  }

  Future<void> addPlaylistItem({
    required String playlistId,
    required String videoId,
    int sortOrder = 0,
  }) async {
    await _client.post(
      '$_base/playlists/$playlistId/items',
      data: {'video_id': videoId, 'sort_order': sortOrder},
    );
  }

  Future<Map<String, dynamic>> listPlaylistItems(
    String playlistId, {
    int limit = 50,
    String? cursor,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/playlists/$playlistId/items',
      // ignore: use_null_aware_elements
      query: {'limit': limit, if (cursor != null) 'cursor': cursor},
    );
    return Map<String, dynamic>.from(response.data!);
  }
}
