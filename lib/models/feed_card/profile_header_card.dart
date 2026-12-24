import '../user_roles.dart';
import 'base.dart';

/// --- SOL TAB (Profil) için kart tipleri ---

class ProfileHeaderCard extends FeedCard implements Collectible {
  final String username;
  final String avatarUrl;
  final String bio;
  final int followerCount;
  final String firstName;
  final String lastName;
  final String email;
  final String phoneNo;
  final bool isActive;
  final bool isPrivate;
  final String country;
  final String gender;
  final String birthDate;
  final UserRoles roles;

  const ProfileHeaderCard({
    required String id,
    required this.username,
    required this.avatarUrl,
    required this.bio,
    required this.firstName,
    required this.lastName,
    required this.email,
    required this.phoneNo,
    required this.isActive,
    required this.isPrivate,
    required this.country,
    required this.gender,
    required this.birthDate,
    this.followerCount = 0,
    this.roles = const UserRoles(),
  }) : super(id);

  String get fullName => "$firstName $lastName".trim();

  ProfileHeaderCard copyWith({
    String? username,
    String? avatarUrl,
    String? bio,
    String? firstName,
    String? lastName,
    String? email,
    String? phoneNo,
    bool? isActive,
    bool? isPrivate,
    String? country,
    String? gender,
    String? birthDate,
    int? followerCount,
    UserRoles? roles,
  }) {
    return ProfileHeaderCard(
      id: id,
      username: username ?? this.username,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      bio: bio ?? this.bio,
      firstName: firstName ?? this.firstName,
      lastName: lastName ?? this.lastName,
      email: email ?? this.email,
      phoneNo: phoneNo ?? this.phoneNo,
      isActive: isActive ?? this.isActive,
      isPrivate: isPrivate ?? this.isPrivate,
      country: country ?? this.country,
      gender: gender ?? this.gender,
      birthDate: birthDate ?? this.birthDate,
      followerCount: followerCount ?? this.followerCount,
      roles: roles ?? this.roles,
    );
  }

  @override
  (String, String) toCollectionPreview() => (fullName, avatarUrl);
}
