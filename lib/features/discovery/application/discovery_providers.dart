import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../data/repositories/discovery_repository.dart';
import '../../../models/feed_card/feed_card.dart';
import '../../../models/product_card/dating_swipe_card.dart';
import '../../../models/product_card/social_feed_card.dart';
import '../../../models/product_card/video_feed_card.dart';
import '../../../models/product_card/youtube_feed_card.dart';
import 'media_feed_providers.dart';

part 'discovery_providers.g.dart';

/// Repository'yi enjekte eden provider. Test ederken veya gerçek API'ye
/// geçerken burada `overrideWithValue` ile mock/gerçek repository'yi
/// değiştirebilirsin — geri kalan hiçbir şeye dokunmadan.
@riverpod
DiscoveryRepository discoveryRepository(Ref ref) {
  return MockDiscoveryRepository();
}

/// Orta tab'ın state'i: kart listesi + sayfalama.
/// `VerticalCardFeed.onReachEnd` bu notifier'ın `loadMore()` metodunu çağırır.
@riverpod
class DiscoveryFeed extends _$DiscoveryFeed {
  static const _pageSize = 10;

  int _page = 0;
  bool _hasMore = true;
  bool _isLoadingMore = false;

  @override
  Future<List<FeedCard>> build() async {
    _page = 0;
    _hasMore = true;

    // 1) Sosyal veriler — paralel, hata olursa boş
    final posts = await ref
        .watch(postFeedProvider.future)
        .catchError((_) => <SocialPost>[]);
    final reels = await ref
        .watch(reelFeedProvider.future)
        .catchError((_) => <FeedVideoItem>[]);
    final stories = await ref
        .watch(storyFeedProvider.future)
        .catchError((_) => <StoryItem>[]);

    // 2) Mock diğer kartlar — sosyal kartları hariç tut
    final repo = ref.watch(discoveryRepositoryProvider);
    final mockCards = await repo.fetchFeed(page: _page, pageSize: _pageSize);
    final filteredMock = mockCards
        .where((c) => c is! SocialFeedCard && c is! VideoFeedCard)
        .toList();

    // 3) Birleştir
    return _combine(posts, reels, stories, filteredMock);
  }

  List<FeedCard> _combine(
    List<SocialPost> posts,
    List<FeedVideoItem> reels,
    List<StoryItem> stories,
    List<FeedCard> mockCards,
  ) {
    final cards = <FeedCard>[];
    if (posts.isNotEmpty || stories.isNotEmpty) {
      cards.add(
        SocialFeedCard(
          id: "social_main",
          stories: stories,
          seedPosts: posts,
          isReel: false,
        ),
      );
    }
    if (reels.isNotEmpty) {
      cards.add(VideoFeedCard(id: "video_feed_main", seedVideos: reels));
    }
    cards.add(const DatingSwipeCard(id: "dating_swipe_main"));
    cards.add(const YoutubeFeedCard(id: "youtube_feed_main"));
    cards.add(const SecondHandFeedCard(id: "second_hand_feed_main"));
    cards.addAll(mockCards);
    return cards;
  }

  Future<void> loadMore() async {
    if (_isLoadingMore || !_hasMore) return;
    final current = state.value;
    if (current == null) return;

    _isLoadingMore = true;
    try {
      // Mock sayfala
      final nextPage = _page + 1;
      final repo = ref.read(discoveryRepositoryProvider);
      final newMock = await repo.fetchFeed(page: nextPage, pageSize: _pageSize);
      final filtered = newMock
          .where((c) => c is! SocialFeedCard && c is! VideoFeedCard)
          .toList();

      if (filtered.isEmpty) {
        _hasMore = false;
      } else {
        _page = nextPage;
        state = AsyncData([...current, ...filtered]);
      }
    } finally {
      _isLoadingMore = false;
    }
  }

  Future<void> refresh() async {
    _page = 0;
    _hasMore = true;
    ref.invalidate(postFeedProvider);
    ref.invalidate(reelFeedProvider);
    ref.invalidate(storyFeedProvider);
    state = const AsyncLoading();
    state = await AsyncValue.guard(() => build());
  }
}
