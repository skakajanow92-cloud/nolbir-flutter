class SecondHandListing {
  final String id;
  final int sellerUserId;
  final int categoryCode;
  final int countryCode;
  final String title;
  final String? description;
  final String price;
  final int currency;
  final int itemCondition;
  final int listingStatus;
  final String? locationCity;
  final int viewCount;
  final DateTime createdAt;
  final DateTime? soldAt;
  final DateTime? expiresAt;
  final int mediaCount;
  final String? coverUrl;
  final String? coverAssetId;
  final bool coverReady;

  const SecondHandListing({
    required this.id,
    required this.sellerUserId,
    required this.categoryCode,
    required this.countryCode,
    required this.title,
    this.description,
    required this.price,
    required this.currency,
    this.itemCondition = 1,
    this.listingStatus = 1,
    this.locationCity,
    this.viewCount = 0,
    required this.createdAt,
    this.soldAt,
    this.expiresAt,
    this.mediaCount = 0,
    this.coverUrl,
    this.coverAssetId,
    this.coverReady = false,
  });

  factory SecondHandListing.fromJson(Map<String, dynamic> j) =>
      SecondHandListing(
        id: j['listing_id'] as String,
        sellerUserId: (j['seller_user_id'] as num?)?.toInt() ?? 0,
        categoryCode: (j['category_code'] as num?)?.toInt() ?? 0,
        countryCode: (j['country_code'] as num?)?.toInt() ?? 0,
        title: j['title'] as String? ?? '',
        description: j['description'] as String?,
        price: j['price'] as String? ?? '0',
        currency: (j['currency'] as num?)?.toInt() ?? 0,
        itemCondition: (j['item_condition'] as num?)?.toInt() ?? 1,
        listingStatus: (j['listing_status'] as num?)?.toInt() ?? 1,
        locationCity: j['location_city'] as String?,
        viewCount: (j['view_count'] as num?)?.toInt() ?? 0,
        createdAt:
            DateTime.tryParse(j['created_at'] as String? ?? '') ??
            DateTime.now(),
        soldAt: j['sold_at'] != null
            ? DateTime.tryParse(j['sold_at'] as String)
            : null,
        expiresAt: j['expires_at'] != null
            ? DateTime.tryParse(j['expires_at'] as String)
            : null,
        mediaCount: (j['media_count'] as num?)?.toInt() ?? 0,
        coverUrl: j['cover'] is Map ? (j['cover']['url'] as String?) : null,
        coverAssetId: j['cover'] is Map
            ? (j['cover']['asset_id'] as String?)
            : null,
        coverReady: j['cover'] is Map && j['cover']['ready'] == true,
      );

  String get statusLabel => switch (listingStatus) {
    0 => 'Taslak',
    1 => 'Yayında',
    2 => 'Satıldı',
    3 => 'Kaldırıldı',
    4 => 'Silindi',
    _ => 'Bilinmiyor',
  };
}

class SecondHandMedia {
  final String assetId;
  final int role;
  final int sortOrder;
  final String? url;
  final bool ready;

  const SecondHandMedia({
    required this.assetId,
    required this.role,
    this.sortOrder = 0,
    this.url,
    this.ready = false,
  });

  factory SecondHandMedia.fromJson(Map<String, dynamic> j) => SecondHandMedia(
    assetId: j['asset_id'] as String? ?? '',
    role: (j['role'] as num?)?.toInt() ?? 0,
    sortOrder: (j['sort_order'] as num?)?.toInt() ?? 0,
    url: j['url'] as String?,
    ready: j['ready'] == true,
  );
}

class SecondHandListingDetail {
  final String id;
  final int sellerUserId;
  final String sellerUsername;
  final String sellerFullName;
  final int categoryCode;
  final int countryCode;
  final String title;
  final String? description;
  final String price;
  final int currency;
  final int itemCondition;
  final int listingStatus;
  final String? locationCity;
  final int viewCount;
  final List<SecondHandMedia> media;
  final DateTime createdAt;

  const SecondHandListingDetail({
    required this.id,
    required this.sellerUserId,
    required this.sellerUsername,
    required this.sellerFullName,
    required this.categoryCode,
    required this.countryCode,
    required this.title,
    this.description,
    required this.price,
    required this.currency,
    this.itemCondition = 1,
    this.listingStatus = 1,
    this.locationCity,
    this.viewCount = 0,
    this.media = const [],
    required this.createdAt,
  });

  factory SecondHandListingDetail.fromJson(
    Map<String, dynamic> j,
  ) => SecondHandListingDetail(
    id: j['listing_id'] as String,
    sellerUserId:
        (j['seller'] is Map
            ? (j['seller']['user_id'] as num?)?.toInt()
            : null) ??
        0,
    sellerUsername:
        (j['seller'] is Map ? (j['seller']['username'] as String?) : null) ??
        '',
    sellerFullName:
        (j['seller'] is Map ? (j['seller']['full_name'] as String?) : null) ??
        '',
    categoryCode: (j['category_code'] as num?)?.toInt() ?? 0,
    countryCode: (j['country_code'] as num?)?.toInt() ?? 0,
    title: j['title'] as String? ?? '',
    description: j['description'] as String?,
    price: j['price'] as String? ?? '0',
    currency: (j['currency'] as num?)?.toInt() ?? 0,
    itemCondition: (j['item_condition'] as num?)?.toInt() ?? 1,
    listingStatus: (j['listing_status'] as num?)?.toInt() ?? 1,
    locationCity: j['location'] is Map
        ? (j['location']['city'] as String?)
        : null,
    viewCount: (j['view_count'] as num?)?.toInt() ?? 0,
    media: ((j['media'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => SecondHandMedia.fromJson(Map<String, dynamic>.from(m)))
        .toList(),
    createdAt:
        DateTime.tryParse(j['created_at'] as String? ?? '') ?? DateTime.now(),
  );
}
