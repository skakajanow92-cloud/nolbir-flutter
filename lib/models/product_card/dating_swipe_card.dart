import '../feed_card/base.dart';

class DatingGalleryPhoto {
  final String mediaAssetId;
  final int slotNo;
  final String? caption;
  final bool isPrimary;
  final String? url;
  final bool ready;

  const DatingGalleryPhoto({
    required this.mediaAssetId,
    required this.slotNo,
    this.caption,
    this.isPrimary = false,
    this.url,
    this.ready = false,
  });

  factory DatingGalleryPhoto.fromJson(Map<String, dynamic> j) =>
      DatingGalleryPhoto(
        mediaAssetId: j['media_asset_id'] as String? ?? '',
        slotNo: (j['slot_no'] as num?)?.toInt() ?? 0,
        caption: j['caption'] as String?,
        isPrimary: j['is_primary'] == true,
        url: j['url'] as String?,
        ready: j['ready'] == true,
      );
}

class DatingProfile {
  final int id; // userId
  final String userName;
  final String fullName;
  final int galleryCount;
  final List<DatingGalleryPhoto> photos;

  const DatingProfile({
    required this.id,
    required this.userName,
    required this.fullName,
    this.galleryCount = 0,
    this.photos = const [],
  });

  factory DatingProfile.fromJson(Map<String, dynamic> j) => DatingProfile(
    id: (j['user_id'] as num).toInt(),
    userName: j['user_name'] as String? ?? '',
    fullName: j['full_name'] as String? ?? '',
    galleryCount: (j['gallery_count'] as num?)?.toInt() ?? 0,
    photos: ((j['photos'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => DatingGalleryPhoto.fromJson(Map<String, dynamic>.from(m)))
        .toList(),
  );

  DatingGalleryPhoto? get primaryPhoto {
    for (final p in photos) {
      if (p.isPrimary) return p;
    }
    return photos.isNotEmpty ? photos.first : null;
  }

  String get primaryPhotoUrl => primaryPhoto?.url ?? '';
}

class DatingSwipeCard extends FeedCard {
  const DatingSwipeCard({required String id}) : super(id);
}
