import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../models/feed_card/feed_card.dart';
import 'profile_mock/profile_mock.dart';
import 'cart_mock/cart_mock.dart';

/// Sol tab (Profil) veri kaynağı sözleşmesi.
abstract class ProfileRepository {
  Future<List<FeedCard>> fetchProfileFeed(String userId);

  /// Kullanıcının kapsamlı profilini döner (backend `/api/v1/auth/me`).
  /// Dönüş: `buildProfileResponse` çıktısındaki `user` objesi.
  Future<Map<String, dynamic>> fetchMe();

  Future<void> addPost(FeedCard post);
}

/// Demo verisi — her profil modülünün kendi dosyasında.
class MockProfileRepository implements ProfileRepository {
  final List<FeedCard> _cards = [
    buildHeaderMock(),
    buildWalletMock(),
    buildInsuranceMock(),
    buildTravelMock(),
    buildAccommodationMock(),
    buildFoodMock(),
    buildDonationMock(),
    buildEngagementMock(),
    buildCareerMock(),
    buildDatingMock(),
    buildChannelsMock(),
    buildStreamingMock(),
    buildEducationMock(),
    buildHealthMock(),
    buildEventMock(),
    buildEstateMock(),
    buildTaxiMock(),
    buildCargoMock(),
    buildPortfolioMock(),
    buildSportMock(),
    buildBetMock(),
    buildSmartHomeMock(),
    buildVehicleMock(),
    buildHostingMock(),
    buildMarketCartMock(),
    buildSecondHandCartMock(),
    buildTicketCartMock(),
    buildHotelCartMock(),
    buildFoodCartMock(),
    buildBankCartMock(),
    buildPharmacyCartMock(),
    buildEventTicketCartMock(),
    buildHostingCartMock(),
    buildSubscriptionCartMock(),
    ...buildPostsMock(),
  ];

  @override
  Future<List<FeedCard>> fetchProfileFeed(String userId) async {
    await Future.delayed(const Duration(milliseconds: 300));
    return List.unmodifiable(_cards);
  }

  @override
  Future<Map<String, dynamic>> fetchMe() async {
    await Future.delayed(const Duration(milliseconds: 200));
    return {
      "id": 0,
      "email": "mock@nolbir.dev",
      "user_name": "mockuser",
      "full_name": "Mock User",
      "gender": "UNSPECIFIED",
      "nationality_country": "TURKIYE",
      "profile": {"avatar_url": "", "bio": ""},
    };
  }

  @override
  Future<void> addPost(FeedCard post) async {
    await Future.delayed(const Duration(milliseconds: 200));
    _cards.add(post);
  }
}

/// Gerçek backend'e bağlı implementasyon.
class DioProfileRepository implements ProfileRepository {
  final ApiClient _client;

  DioProfileRepository({ApiClient? client})
    : _client = client ?? ApiClient.main;

  @override
  Future<Map<String, dynamic>> fetchMe() async {
    final response = await _client.get<Map<String, dynamic>>("/api/v1/auth/me");
    final data = response.data!;
    return Map<String, dynamic>.from(data['user'] as Map);
  }

  // İlk turda modül profilleri henüz backend'de yok — mock'tan devam.
  @override
  Future<List<FeedCard>> fetchProfileFeed(String userId) async {
    final mock = MockProfileRepository();
    return mock.fetchProfileFeed(userId);
  }

  @override
  Future<void> addPost(FeedCard post) async {
    // İleride backend'e bağlanacak
    throw const ApiException("Gönderi ekleme henüz bağlanmadı");
  }
}
