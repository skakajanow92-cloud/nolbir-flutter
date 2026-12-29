/// Kullanıcıya başkaları tarafından yapılan ikincil referans türü —
/// bir gönderiden bağımsız, doğrudan profile yapılan atıf/tavsiye/paylaşım.
enum ReferralType { mention, recommendation, share }

extension ReferralTypeLabel on ReferralType {
  String get label => switch (this) {
    ReferralType.mention => "Referans",
    ReferralType.recommendation => "Arkadaşa Tavsiye",
    ReferralType.share => "Paylaşım",
  };
}

class ReferralMention {
  final String id;
  final String fromUsername;
  final ReferralType type;
  final String? note;
  final DateTime date;

  const ReferralMention({
    required this.id,
    required this.fromUsername,
    required this.type,
    this.note,
    required this.date,
  });

  factory ReferralMention.fromJson(Map<String, dynamic> j) => ReferralMention(
    id: (j['id'] ?? '').toString(),
    fromUsername: (j['from_username'] ?? '').toString(),
    type: _parseReferralType(j['type']),
    note: j['note'] as String?,
    date: j['date'] != null
        ? DateTime.tryParse(j['date'] as String) ?? DateTime.now()
        : DateTime.now(),
  );

  static ReferralType _parseReferralType(dynamic v) {
    switch (v?.toString().toUpperCase()) {
      case 'MENTION':
      case 'REFERRAL':
        return ReferralType.mention;
      case 'RECOMMENDATION':
        return ReferralType.recommendation;
      case 'SHARE':
        return ReferralType.share;
      default:
        return ReferralType.mention;
    }
  }
}

class PostDiscussion {
  final String id;
  final String postCaption;
  final int commentCount;
  final int replyCount;
  final int impressionCount;

  const PostDiscussion({
    required this.id,
    required this.postCaption,
    required this.commentCount,
    this.replyCount = 0,
    this.impressionCount = 0,
  });

  int get totalDiscussion => commentCount + replyCount;

  factory PostDiscussion.fromJson(Map<String, dynamic> j) => PostDiscussion(
    id: (j['id'] ?? '').toString(),
    postCaption: (j['post_caption'] ?? '').toString(),
    commentCount: (j['comment_count'] as num?)?.toInt() ?? 0,
    replyCount: (j['reply_count'] as num?)?.toInt() ?? 0,
    impressionCount: (j['impression_count'] as num?)?.toInt() ?? 0,
  );
}

class EngagementSummary {
  final int followerCount;
  final int followingCount;
  final int totalPosts;
  final int totalImpressions;
  final int totalComments;
  final int totalReplies;
  final int totalReferrals;
  final int friendCount;

  const EngagementSummary({
    this.followerCount = 0,
    this.followingCount = 0,
    this.totalPosts = 0,
    this.totalImpressions = 0,
    this.totalComments = 0,
    this.totalReplies = 0,
    this.totalReferrals = 0,
    this.friendCount = 0,
  });

  factory EngagementSummary.fromJson(Map<String, dynamic> j) =>
      EngagementSummary(
        followerCount: (j['follower_count'] as num?)?.toInt() ?? 0,
        followingCount: (j['following_count'] as num?)?.toInt() ?? 0,
        totalPosts: (j['total_posts'] as num?)?.toInt() ?? 0,
        totalImpressions: (j['total_impressions'] as num?)?.toInt() ?? 0,
        totalComments: (j['total_comments'] as num?)?.toInt() ?? 0,
        totalReplies: (j['total_replies'] as num?)?.toInt() ?? 0,
        totalReferrals: (j['total_referrals'] as num?)?.toInt() ?? 0,
        friendCount: (j['friend_count'] as num?)?.toInt() ?? 0,
      );
}

/// Takip önerisi — graph_service `suggestFollows`'tan gelir.
/// "Arkadaşının takip ettiği" veya "takip ettiğinin arkadaşı" — ortak
/// kaynak sayısına göre sıralı.
class SuggestedFollow {
  final int userId;
  final String userName;
  final int
  sourceCount; // kaç ortak kaynak (arkadaş + takip) bu kullanıcıyı takip ediyor

  const SuggestedFollow({
    required this.userId,
    required this.userName,
    required this.sourceCount,
  });

  factory SuggestedFollow.fromJson(Map<String, dynamic> j) => SuggestedFollow(
    userId: (j['user_id'] as num?)?.toInt() ?? 0,
    userName: (j['user_name'] ?? '').toString(),
    sourceCount: (j['source_count'] as num?)?.toInt() ?? 0,
  );
}

/// Kullanıcı keşfi — public profiller.
class DiscoverUser {
  final int userId;
  final String userName;
  final String? fullName;
  final int followerCount;
  final int followingCount;
  final int postCount;

  const DiscoverUser({
    required this.userId,
    required this.userName,
    this.fullName,
    this.followerCount = 0,
    this.followingCount = 0,
    this.postCount = 0,
  });

  factory DiscoverUser.fromJson(Map<String, dynamic> j) => DiscoverUser(
    userId: (j['user_id'] as num?)?.toInt() ?? 0,
    userName: (j['user_name'] ?? '').toString(),
    fullName: j['full_name'] as String?,
    followerCount: (j['follower_count'] as num?)?.toInt() ?? 0,
    followingCount: (j['following_count'] as num?)?.toInt() ?? 0,
    postCount: (j['post_count'] as num?)?.toInt() ?? 0,
  );
}
