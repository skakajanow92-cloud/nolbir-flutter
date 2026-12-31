import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../data/repositories/media_feed_repository.dart';
import '../../../models/product_card/social_feed_card.dart';
import '../../../models/product_card/video_feed_card.dart';

part 'media_feed_providers.g.dart';

@riverpod
MediaFeedRepository mediaFeedRepository(Ref ref) => MediaFeedRepository();

/// Post feed — sayfalama ile.
@riverpod
class PostFeed extends _$PostFeed {
  static const _pageSize = 20;
  String? _cursor;
  bool _hasMore = true;
  bool _loadingMore = false;

  @override
  Future<List<SocialPost>> build() async {
    _cursor = null;
    _hasMore = true;
    final repo = ref.watch(mediaFeedRepositoryProvider);
    final cached = await repo.cachedPosts();
    if (cached != null) {
      _cursor = cached.nextCursor;
      _hasMore = cached.hasMore;
      Future(() async {
        try {
          final fresh = await repo.fetchPosts(limit: _pageSize);
          if (!ref.mounted) return;
          _cursor = fresh.nextCursor;
          _hasMore = fresh.hasMore;
          state = AsyncData(fresh.items);
        } catch (_) {
          // bağlantı yoksa önbellekteki liste kalır
        }
      });
      return cached.items;
    }
    final page = await repo.fetchPosts(limit: _pageSize);
    _cursor = page.nextCursor;
    _hasMore = page.hasMore;
    return page.items;
  }

  Future<void> loadMore() async {
    if (_loadingMore || !_hasMore) return;
    final current = state.value;
    if (current == null) return;
    _loadingMore = true;
    try {
      final repo = ref.read(mediaFeedRepositoryProvider);
      final page = await repo.fetchPosts(limit: _pageSize, cursor: _cursor);
      _cursor = page.nextCursor;
      _hasMore = page.hasMore;
      state = AsyncData([...current, ...page.items]);
    } finally {
      _loadingMore = false;
    }
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      _cursor = null;
      _hasMore = true;
      final page = await ref
          .read(mediaFeedRepositoryProvider)
          .fetchPosts(limit: _pageSize);
      _cursor = page.nextCursor;
      _hasMore = page.hasMore;
      return page.items;
    });
  }
}

/// Reel feed — sayfalama ile.
@riverpod
class ReelFeed extends _$ReelFeed {
  static const _pageSize = 20;
  String? _cursor;
  bool _hasMore = true;
  bool _loadingMore = false;
  bool _refreshing = false;

  @override
Future<List<FeedVideoItem>> build() async {
  _cursor = null;
  _hasMore = true;
  _refreshing = false;
  final repo = ref.watch(mediaFeedRepositoryProvider);
  final cached = await repo.cachedReels();
  if (cached != null) {
    _cursor = cached.nextCursor;
    _hasMore = cached.hasMore;
    _refreshing = true;
    Future(() async {
      try {
        final fresh = await repo.fetchReels(limit: _pageSize);
        if (!ref.mounted) return;
        _cursor = fresh.nextCursor;
        _hasMore = fresh.hasMore;
        state = AsyncData(fresh.items);
      } catch (_) {
        // bağlantı yoksa önbellekteki liste kalır
      } finally {
        _refreshing = false;
      }
    });
    return cached.items;
  }
  final page = await repo.fetchReels(limit: _pageSize);
  _cursor = page.nextCursor;
  _hasMore = page.hasMore;
  return page.items;
}

  Future<void> loadMore() async {
    if (_loadingMore || _refreshing || !_hasMore) return;
    if (_loadingMore || !_hasMore) return;
    final current = state.value;
    if (current == null) return;
    _loadingMore = true;
    try {
      final repo = ref.read(mediaFeedRepositoryProvider);
      final page = await repo.fetchReels(limit: _pageSize, cursor: _cursor);
      _cursor = page.nextCursor;
      _hasMore = page.hasMore;
      state = AsyncData([...current, ...page.items]);
    } finally {
      _loadingMore = false;
    }
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      _cursor = null;
      _hasMore = true;
      final page = await ref
          .read(mediaFeedRepositoryProvider)
          .fetchReels(limit: _pageSize);
      _cursor = page.nextCursor;
      _hasMore = page.hasMore;
      return page.items;
    });
  }
}

/// Story feed.
@riverpod
Future<List<StoryItem>> storyFeed(Ref ref) {
  return ref.watch(mediaFeedRepositoryProvider).fetchStories();
}
