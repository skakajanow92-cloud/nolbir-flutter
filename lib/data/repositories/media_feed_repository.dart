import '../../core/network/api_client.dart';
import '../../core/storage/local_store.dart';
import '../../core/storage/storage_boxes.dart';
import '../../models/product_card/social_feed_card.dart';
import '../../models/product_card/video_feed_card.dart';

/// Sosyal medya feed'i — post, reel, story.
/// Backend: /api/v1/media/*
class MediaFeedRepository {
  final ApiClient _client;
  MediaFeedRepository({ApiClient? client}) : _client = client ?? ApiClient.main;

  static const _base = '/api/v1/media';

  Future<MediaFeedPage<SocialPost>?> cachedPosts() async {
    final store = await LocalStore.open(StorageBoxes.cache);
    final data = store.readMap('feed_posts');
    return data == null ? null : _parsePostPage(data);
  }

  Future<MediaFeedPage<FeedVideoItem>?> cachedReels() async {
    final store = await LocalStore.open(StorageBoxes.cache);
    final data = store.readMap('feed_reels');
    return data == null ? null : _parseReelPage(data);
  }

  /// Post feed — GET /api/v1/media/posts
  Future<MediaFeedPage<SocialPost>> fetchPosts({
    int limit = 20,
    String? cursor,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/posts',
      query: {'limit': limit, 'cursor': ?cursor},
    );
    if (cursor == null) {
      final store = await LocalStore.open(StorageBoxes.cache);
      await store.write('feed_posts', response.data);
    }
    return _parsePostPage(response.data!);
  }

  /// Reel feed — GET /api/v1/media/reels
  Future<MediaFeedPage<FeedVideoItem>> fetchReels({
    int limit = 20,
    String? cursor,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/reels',
      query: {'limit': limit, 'cursor': ?cursor},
    );
    if (cursor == null) {
      final store = await LocalStore.open(StorageBoxes.cache);
      await store.write('feed_reels', response.data);
    }
    return _parseReelPage(response.data!);
  }

  /// Story feed — GET /api/v1/media/stories/feed (auth gerekli)
  Future<List<StoryItem>> fetchStories() async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/stories/feed',
    );
    final stories = (response.data!['stories'] as List?) ?? const [];
    return stories
        .whereType<Map>()
        .map((m) => _parseStory(Map<String, dynamic>.from(m)))
        .toList();
  }

  // ============================================================
  // LİKE / COMMENT / VIEW
  // ============================================================
  Future<void> likePost(String postId) async {
    await _client.post('$_base/posts/$postId/like', data: {});
  }

  Future<void> unlikePost(String postId) async {
    await _client.delete('$_base/posts/$postId/like', data: {});
  }

  Future<void> recordPostView(String postId) async {
    await _client.post('$_base/posts/$postId/view', data: {});
  }

  Future<void> addComment({
    required String postId,
    required String text,
    int? parentCommentId,
  }) async {
    await _client.post(
      '$_base/posts/$postId/comments',
      data: {
        'text': text,
        'parent_comment_id': ?parentCommentId,
      },
    );
  }

  Future<List<PostComment>> fetchComments({
    required String postId,
    int limit = 50,
    String? cursor,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$_base/posts/$postId/comments',
      query: {'limit': limit, 'cursor': ?cursor},
    );
    final items = (response.data!['items'] as List?) ?? const [];
    return items
        .whereType<Map>()
        .map((m) => PostComment.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  // ============================================================
  // PARSER'LAR
  // ============================================================
  MediaFeedPage<SocialPost> _parsePostPage(Map<String, dynamic> data) {
    final items = (data['items'] as List?) ?? const [];
    return MediaFeedPage(
      items: items
          .whereType<Map>()
          .map((m) => _parsePost(Map<String, dynamic>.from(m)))
          .toList(),
      nextCursor: data['next_cursor'] as String?,
      hasMore: data['has_more'] == true,
    );
  }

  MediaFeedPage<FeedVideoItem> _parseReelPage(Map<String, dynamic> data) {
    final items = (data['items'] as List?) ?? const [];
    return MediaFeedPage(
      items: items
          .whereType<Map>()
          .map((m) => _parseReel(Map<String, dynamic>.from(m)))
          .toList(),
      nextCursor: data['next_cursor'] as String?,
      hasMore: data['has_more'] == true,
    );
  }

  SocialPost _parsePost(Map<String, dynamic> j) {
    final media = (j['media'] as List?) ?? const [];
    final firstMedia = media.isNotEmpty
        ? Map<String, dynamic>.from(media.first as Map)
        : const <String, dynamic>{};
    final mediaUrls = media
        .whereType<Map>()
        .map((m) => (m['url'] as String?) ?? '')
        .where((u) => u.isNotEmpty)
        .toList();
    return SocialPost(
      id: (j['post_id'] ?? '').toString(),
      authorUserId: (j['author_user_id'] as num?)?.toInt() ?? 0,
      username: (j['author_username'] ?? j['username'] ?? '').toString(),
      avatarUrl: (j['author_avatar_url'] ?? '').toString(),
      imageUrl: (firstMedia['url'] ?? '').toString(),
      mediaUrls: mediaUrls,
      caption: (j['caption'] ?? '').toString(),
      likeCount: (j['like_count'] as num?)?.toInt() ?? 0,
      commentCount: (j['comment_count'] as num?)?.toInt() ?? 0,
      viewCount: (j['view_count'] as num?)?.toInt() ?? 0,
      likedByMe: j['liked_by_me'] == true,
      postedAt: j['created_at'] != null
          ? DateTime.tryParse(j['created_at'] as String) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  FeedVideoItem _parseReel(Map<String, dynamic> j) {
    final media = (j['media'] as List?) ?? const [];
    final firstMedia = media.isNotEmpty
        ? Map<String, dynamic>.from(media.first as Map)
        : const <String, dynamic>{};
    return FeedVideoItem(
      id: (j['post_id'] ?? '').toString(),
      authorUserId: (j['author_user_id'] as num?)?.toInt() ?? 0,
      videoUrl: (firstMedia['url'] ?? '').toString(),
      username: (j['author_username'] ?? j['username'] ?? '').toString(),
      avatarUrl: (j['author_avatar_url'] ?? '').toString(),
      description: (j['caption'] ?? '').toString(),
      likeCount: (j['like_count'] as num?)?.toInt() ?? 0,
      commentCount: (j['comment_count'] as num?)?.toInt() ?? 0,
      viewCount: (j['view_count'] as num?)?.toInt() ?? 0,
      likedByMe: j['liked_by_me'] == true,
    );
  }

  StoryItem _parseStory(Map<String, dynamic> j) {
    final media = j['media'] is Map
        ? Map<String, dynamic>.from(j['media'] as Map)
        : const <String, dynamic>{};
    return StoryItem(
      id: (j['story_id'] ?? '').toString(),
      authorUserId: (j['author_user_id'] as num?)?.toInt() ?? 0,
      username: (j['author_username'] ?? j['username'] ?? '').toString(),
      avatarUrl: (j['author_avatar_url'] ?? '').toString(),
      mediaUrl: (media['url'] ?? '').toString(),
      caption: j['caption'] as String?,
      isViewed: j['is_viewed'] == true,
      expiresAt: j['expires_at'] != null
          ? DateTime.tryParse(j['expires_at'] as String)
          : null,
    );
  }
}

/// Feed sayfası — cursor + has_more.
class MediaFeedPage<T> {
  final List<T> items;
  final String? nextCursor;
  final bool hasMore;

  const MediaFeedPage({
    required this.items,
    this.nextCursor,
    this.hasMore = false,
  });
}

/// Yorum — backend /comments cevabından.
class PostComment {
  final int commentId;
  final int userId;
  final String userName;
  final String fullName;
  final int? parentCommentId;
  final String text;
  final int likeCount;
  final DateTime createdAt;

  const PostComment({
    required this.commentId,
    required this.userId,
    required this.userName,
    required this.fullName,
    this.parentCommentId,
    required this.text,
    this.likeCount = 0,
    required this.createdAt,
  });

  factory PostComment.fromJson(Map<String, dynamic> j) {
    final user = j['user'] is Map
        ? Map<String, dynamic>.from(j['user'] as Map)
        : const <String, dynamic>{};
    return PostComment(
      commentId: (j['comment_id'] as num?)?.toInt() ?? 0,
      userId: (user['user_id'] as num?)?.toInt() ?? 0,
      userName: (user['user_name'] ?? '').toString(),
      fullName: (user['full_name'] ?? '').toString(),
      parentCommentId: (j['parent_comment_id'] as num?)?.toInt(),
      text: (j['text'] ?? '').toString(),
      likeCount: (j['like_count'] as num?)?.toInt() ?? 0,
      createdAt: j['created_at'] != null
          ? DateTime.tryParse(j['created_at'] as String) ?? DateTime.now()
          : DateTime.now(),
    );
  }
}
