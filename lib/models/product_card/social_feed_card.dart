import '../feed_card/base.dart';

class StoryItem {
  final String id;
  final int authorUserId;
  final String username;
  final String avatarUrl;
  final String mediaUrl;
  final String? caption;
  final bool isViewed;
  final DateTime? expiresAt;

  const StoryItem({
    required this.id,
    this.authorUserId = 0,
    required this.username,
    this.avatarUrl = "",
    this.mediaUrl = "",
    this.caption,
    this.isViewed = false,
    this.expiresAt,
  });
}

class SocialPost {
  final String id;
  final int authorUserId;
  final String username;
  final String avatarUrl;
  final String imageUrl;
  final List<String> mediaUrls;
  final String caption;
  final int likeCount;
  final int commentCount;
  final int viewCount;
  final bool likedByMe;
  final DateTime postedAt;

  const SocialPost({
    required this.id,
    this.authorUserId = 0,
    required this.username,
    required this.imageUrl,
    required this.caption,
    required this.postedAt,
    this.avatarUrl = "",
    this.mediaUrls = const [],
    this.likeCount = 0,
    this.commentCount = 0,
    this.viewCount = 0,
    this.likedByMe = false,
  });
}

class SocialFeedCard extends FeedCard implements Collectible, LiveCollectible {
  final List<StoryItem> stories;
  final List<SocialPost> seedPosts;
  final bool isReel;

  const SocialFeedCard({
    required String id,
    required this.stories,
    required this.seedPosts,
    this.isReel = false,
  }) : super(id);

  @override
  (String, String) toCollectionPreview() => (
    isReel ? "Reels Akışı" : "Sosyal Akış",
    seedPosts.isNotEmpty ? seedPosts.first.imageUrl : "",
  );
}
