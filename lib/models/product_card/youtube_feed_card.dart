import '../feed_card/base.dart';

class YoutubeChannel {
  final String id;
  final String name;
  final String handle;
  final String avatarUrl;
  final int subscriberCount;

  const YoutubeChannel({
    required this.id,
    required this.name,
    this.handle = '',
    this.avatarUrl = '',
    this.subscriberCount = 0,
  });

  factory YoutubeChannel.fromJson(Map<String, dynamic> j) => YoutubeChannel(
    id: j['channel_id'] as String? ?? '',
    name: j['channel_name'] as String? ?? '',
    handle: j['channel_handle'] as String? ?? '',
    avatarUrl: j['avatar_url'] as String? ?? '',
    subscriberCount: (j['subscriber_count'] as num?)?.toInt() ?? 0,
  );
}

class LongVideoItem {
  final String id;
  final String title;
  final String thumbnailUrl;
  final Duration duration;
  final YoutubeChannel channel;
  final int viewCount;
  final DateTime uploadedAt;
  final bool isSubscribed;
  final String videoUrl;

  const LongVideoItem({
    required this.id,
    required this.title,
    required this.channel,
    required this.uploadedAt,
    this.thumbnailUrl = '',
    this.duration = const Duration(minutes: 5),
    this.viewCount = 0,
    this.isSubscribed = false,
    this.videoUrl = '',
  });

  factory LongVideoItem.fromJson(Map<String, dynamic> j) => LongVideoItem(
    id: j['video_id'] as String? ?? '',
    title: j['title'] as String? ?? '',
    thumbnailUrl: j['thumbnail_url'] as String? ?? '',
    duration: Duration(seconds: (j['duration_seconds'] as num?)?.toInt() ?? 0),
    channel: j['channel'] is Map
        ? YoutubeChannel.fromJson(
            Map<String, dynamic>.from(j['channel'] as Map),
          )
        : const YoutubeChannel(id: '', name: ''),
    viewCount: (j['view_count'] as num?)?.toInt() ?? 0,
    uploadedAt:
        DateTime.tryParse(j['published_at'] as String? ?? '') ?? DateTime.now(),
    isSubscribed: j['is_subscribed'] == true,
    videoUrl: (j['media'] is Map ? (j['media']['url'] as String?) : null) ?? '',
  );
}

class YoutubeFeedCard extends FeedCard implements Collectible, LiveCollectible {
  final List<YoutubeChannel> subscribedChannels;
  final List<LongVideoItem> seedVideos;

  const YoutubeFeedCard({
    required String id,
    this.subscribedChannels = const [],
    this.seedVideos = const [],
  }) : super(id);

  @override
  (String, String) toCollectionPreview() => (
    "Video Akışı (Uzun Form)",
    seedVideos.isNotEmpty ? seedVideos.first.thumbnailUrl : "",
  );
}
