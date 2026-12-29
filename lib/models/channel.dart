/// Bir kanala ait tek bir video.
class ChannelVideo {
  final String id;
  final String title;
  final String? thumbnailUrl;
  final Duration duration;
  final int viewCount;
  final int commentCount;
  final int likeCount;
  final DateTime publishedDate;
  final String videoUrl;

  const ChannelVideo({
    required this.id,
    required this.title,
    this.thumbnailUrl,
    required this.duration,
    this.viewCount = 0,
    this.commentCount = 0,
    this.likeCount = 0,
    required this.publishedDate,
    this.videoUrl = '',
  });

  factory ChannelVideo.fromJson(Map<String, dynamic> j) => ChannelVideo(
    id: j['video_id'] as String,
    title: j['title'] as String? ?? '',
    thumbnailUrl: j['thumbnail_url'] as String?,
    duration: Duration(seconds: (j['duration_seconds'] as num?)?.toInt() ?? 0),
    viewCount: (j['view_count'] as num?)?.toInt() ?? 0,
    commentCount: (j['comment_count'] as num?)?.toInt() ?? 0,
    likeCount: (j['like_count'] as num?)?.toInt() ?? 0,
    publishedDate:
        DateTime.tryParse(j['published_at'] as String? ?? '') ?? DateTime.now(),
    videoUrl: (j['media'] is Map ? (j['media']['url'] as String?) : null) ?? '',
  );
}

/// Kullanıcının yönettiği tek bir kanal (özet — videolar lazy yüklenir).
class Channel {
  final String id;
  final String name;
  final String handle;
  final String? avatarUrl;
  final String description;
  final int subscriberCount;
  final int videoCount;
  final bool isPublic;
  final DateTime createdDate;

  const Channel({
    required this.id,
    required this.name,
    this.handle = '',
    this.avatarUrl,
    this.description = '',
    this.subscriberCount = 0,
    this.videoCount = 0,
    this.isPublic = true,
    required this.createdDate,
  });

  factory Channel.fromJson(Map<String, dynamic> j) => Channel(
    id: j['channel_id'] as String,
    name: j['channel_name'] as String? ?? '',
    handle: j['channel_handle'] as String? ?? '',
    avatarUrl: j['avatar_url'] as String?,
    description: j['description'] as String? ?? '',
    subscriberCount: (j['subscriber_count'] as num?)?.toInt() ?? 0,
    videoCount: (j['video_count'] as num?)?.toInt() ?? 0,
    isPublic: j['is_public'] == true,
    createdDate:
        DateTime.tryParse(j['created_at'] as String? ?? '') ?? DateTime.now(),
  );
}
