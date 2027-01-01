class UserSession {
  final int userId;
  final String email;
  final String userName;
  final String fullName;
  final String? phoneNo;
  final bool isActive;
  final bool isPrivate;
  final String? gender;
  final String? birthDate;
  final int? nationalityCountryCode;
  final String? nationalityCountry;
  final String? avatarUrl;
  final String? bio;
  final String? tagline;
  final String? sexualOrientation;
  final String? relationshipGoal;
  final List<Map<String, dynamic>> interests;
  final int friendCount;
  final int followerCount;
  final int followingCount;
  final Map<String, dynamic> roles;

  const UserSession({
    required this.userId,
    required this.email,
    required this.userName,
    required this.fullName,
    this.phoneNo,
    this.isActive = true,
    this.isPrivate = false,
    this.gender,
    this.birthDate,
    this.nationalityCountryCode,
    this.nationalityCountry,
    this.avatarUrl,
    this.bio,
    this.tagline,
    this.sexualOrientation,
    this.relationshipGoal,
    this.interests = const [],
    this.friendCount = 0,
    this.followerCount = 0,
    this.followingCount = 0,
    this.roles = const {},
  });

  factory UserSession.fromMe(Map<String, dynamic> me) {
    final profile = me['profile'] is Map
        ? Map<String, dynamic>.from(me['profile'] as Map)
        : <String, dynamic>{};
    final engagement = me['engagement'] is Map
        ? Map<String, dynamic>.from(me['engagement'] as Map)
        : <String, dynamic>{};
    final summary = engagement['summary'] is Map
        ? Map<String, dynamic>.from(engagement['summary'] as Map)
        : <String, dynamic>{};
    return UserSession(
      userId: (me['id'] as num?)?.toInt() ?? 0,
      email: me['email'] as String? ?? '',
      userName: me['user_name'] as String? ?? '',
      fullName: me['full_name'] as String? ?? '',
      phoneNo: me['phone_no'] as String?,
      isActive: me['is_active'] == true,
      isPrivate: me['is_private'] == true,
      gender: me['gender'] as String?,
      birthDate: me['birth_date'] as String?,
      nationalityCountryCode: (me['nationality_country_code'] as num?)?.toInt(),
      nationalityCountry: me['nationality_country'] as String?,
      avatarUrl: profile['avatar_url'] as String?,
      bio: profile['bio'] as String?,
      tagline: profile['tagline'] as String?,
      sexualOrientation: profile['sexual_orientation'] as String?,
      relationshipGoal: profile['relationship_goal'] as String?,
      interests: ((profile['interests'] as List?) ?? const [])
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList(),
      friendCount: (summary['friend_count'] as num?)?.toInt() ?? 0,
      followerCount: (summary['follower_count'] as num?)?.toInt() ?? 0,
      followingCount: (summary['following_count'] as num?)?.toInt() ?? 0,
      roles: me['roles'] is Map
          ? Map<String, dynamic>.from(me['roles'] as Map)
          : <String, dynamic>{},
    );
  }

  /// Login/register cevabındaki `user` objesinden (kısmi) — Hive'a ilk yazım için.
  factory UserSession.fromAuthUser(Map<String, dynamic> user) {
    final profile = user['profile'] is Map
        ? Map<String, dynamic>.from(user['profile'] as Map)
        : <String, dynamic>{};
    final engagement = user['engagement'] is Map
        ? Map<String, dynamic>.from(user['engagement'] as Map)
        : <String, dynamic>{};
    final summary = engagement['summary'] is Map
        ? Map<String, dynamic>.from(engagement['summary'] as Map)
        : <String, dynamic>{};
    return UserSession(
      userId: (user['id'] as num?)?.toInt() ?? 0,
      email: user['email'] as String? ?? '',
      userName: user['user_name'] as String? ?? '',
      fullName: user['full_name'] as String? ?? '',
      phoneNo: user['phone_no'] as String?,
      isActive: user['is_active'] == true,
      isPrivate: user['is_private'] == true,
      gender: user['gender'] as String?,
      birthDate: user['birth_date'] as String?,
      nationalityCountryCode: (user['nationality_country_code'] as num?)?.toInt(),
      nationalityCountry: user['nationality_country'] as String?,
      avatarUrl: profile['avatar_url'] as String?,
      bio: profile['bio'] as String?,
      tagline: profile['tagline'] as String?,
      sexualOrientation: profile['sexual_orientation'] as String?,
      relationshipGoal: profile['relationship_goal'] as String?,
      interests: ((profile['interests'] as List?) ?? const [])
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList(),
      friendCount: (summary['friend_count'] as num?)?.toInt() ?? 0,
      followerCount: (summary['follower_count'] as num?)?.toInt() ?? 0,
      followingCount: (summary['following_count'] as num?)?.toInt() ?? 0,
      roles: user['roles'] is Map
          ? Map<String, dynamic>.from(user['roles'] as Map)
          : <String, dynamic>{},
    );
  }

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'email': email,
    'userName': userName,
    'fullName': fullName,
    'phoneNo': phoneNo,
    'isActive': isActive,
    'isPrivate': isPrivate,
    'gender': gender,
    'birthDate': birthDate,
    'nationalityCountryCode': nationalityCountryCode,
    'nationalityCountry': nationalityCountry,
    'avatarUrl': avatarUrl,
    'bio': bio,
    'tagline': tagline,
    'sexualOrientation': sexualOrientation,
    'relationshipGoal': relationshipGoal,
    'interests': interests,
    'friendCount': friendCount,
    'followerCount': followerCount,
    'followingCount': followingCount,
    'roles': roles,
  };

  factory UserSession.fromJson(Map<String, dynamic> j) => UserSession(
    userId: (j['userId'] as num?)?.toInt() ?? 0,
    email: j['email'] as String? ?? '',
    userName: j['userName'] as String? ?? '',
    fullName: j['fullName'] as String? ?? '',
    phoneNo: j['phoneNo'] as String?,
    isActive: j['isActive'] == true,
    isPrivate: j['isPrivate'] == true,
    gender: j['gender'] as String?,
    birthDate: j['birthDate'] as String?,
    nationalityCountryCode: (j['nationalityCountryCode'] as num?)?.toInt(),
    nationalityCountry: j['nationalityCountry'] as String?,
    avatarUrl: j['avatarUrl'] as String?,
    bio: j['bio'] as String?,
    tagline: j['tagline'] as String?,
    sexualOrientation: (j['sexualOrientation'] as String?),
    relationshipGoal: (j['relationshipGoal'] as String?),
    interests: ((j['interests'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList(),
    friendCount: (j['friendCount'] as num?)?.toInt() ?? 0,
    followerCount: (j['followerCount'] as num?)?.toInt() ?? 0,
    followingCount: (j['followingCount'] as num?)?.toInt() ?? 0,
    roles: j['roles'] is Map
        ? Map<String, dynamic>.from(j['roles'] as Map)
        : <String, dynamic>{},
  );
}