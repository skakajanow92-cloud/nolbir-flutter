import '../feed_card/base.dart';

class FeedVideoItem {
  final String id;
  final int authorUserId;
  final String videoUrl;
  final String username;
  final String avatarUrl;
  final String description;
  final int likeCount;
  final int commentCount;
  final int viewCount;
  final bool likedByMe;

  const FeedVideoItem({
    required this.id,
    this.authorUserId = 0,
    required this.videoUrl,
    required this.username,
    this.avatarUrl = "",
    required this.description,
    this.likeCount = 0,
    this.commentCount = 0,
    this.viewCount = 0,
    this.likedByMe = false,
  });
}

class VideoFeedCard extends FeedCard implements Collectible, LiveCollectible {
  final List<FeedVideoItem> seedVideos;

  const VideoFeedCard({required String id, required this.seedVideos})
    : super(id);

  @override
  (String, String) toCollectionPreview() => ("Video Akışı", "");
}
