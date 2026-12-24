import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../models/feed_card/feed_card.dart';
import '../../models/wallet.dart';
import 'profile_mock/profile_mock.dart';
import 'cart_mock/cart_mock.dart';

/// Sol tab (Profil) veri kaynağı sözleşmesi.
abstract class ProfileRepository {
  Future<List<FeedCard>> fetchProfileFeed(String userId);

  /// Kullanıcının kapsamlı profilini döner (backend `/api/v1/auth/me`).
  /// Dönüş: `buildProfileResponse` çıktısındaki `user` objesi.
  Future<Map<String, dynamic>> fetchMe();

  Future<void> addPost(FeedCard post);

  Future<void> updateProfile(Map<String, dynamic> fields);

  Future<void> logout();

  /// Kullanıcının belirtilen para biriminde cüzdanını getirir/oluşturur.
  /// Backend: POST /api/v1/wallets → ensureWallet (idempotent).
  /// `walletType` her zaman 0 (USER) — WORKER (2) sadece backend'de iş
  /// başvurusu onaylanınca otomatik oluşur, frontend'den açılamaz.
  Future<WalletAccount> createWallet({
    required int currencyCode,
    required int walletType,
  });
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
  Future<void> updateProfile(Map<String, dynamic> fields) async {
    await Future.delayed(const Duration(milliseconds: 200));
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
  Future<void> logout() async {
    await Future.delayed(const Duration(milliseconds: 150));
  }

  @override
  Future<void> addPost(FeedCard post) async {
    await Future.delayed(const Duration(milliseconds: 200));
    _cards.add(post);
  }

  @override
  Future<WalletAccount> createWallet({
    required int currencyCode,
    required int walletType,
  }) async {
    await Future.delayed(const Duration(milliseconds: 150));
    return WalletAccount(
      id: 'mock_${DateTime.now().millisecondsSinceEpoch}',
      walletNumber: 'MOCK-${DateTime.now().millisecondsSinceEpoch % 100000}',
      walletType: 'USER', // mock'ta label; gerçekte backend'den gelir
      currency: currencyCode,
      currencyCode: 'TRY', // mock'ta sabit; gerçekte enum'dan
      balance: '0.00',
      walletStatus: 'ACTIVE',
    );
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

  @override
  Future<void> updateProfile(Map<String, dynamic> fields) async {
    await _client.patch('/api/v1/auth/profile', data: fields);
  }

  // İlk turda modül profilleri henüz backend'de yok — mock'tan devam.
  @override
  Future<List<FeedCard>> fetchProfileFeed(String userId) async {
    final mock = MockProfileRepository();
    return mock.fetchProfileFeed(userId);
  }

  @override
  Future<void> logout() async {
    // Backend: POST /api/v1/auth/logout  (auth.authenticate preHandler'lı)
    await _client.post('/api/v1/auth/logout');
  }

  @override
  Future<void> addPost(FeedCard post) async {
    // İleride backend'e bağlanacak
    throw const ApiException("Gönderi ekleme henüz bağlanmadı");
  }

  @override
  Future<WalletAccount> createWallet({
    required int currencyCode,
    required int walletType,
  }) async {
    final response = await _client.post<Map<String, dynamic>>(
      '/api/v1/wallets',
      data: {
        'currency_code': currencyCode, // smallint
        'wallet_type': walletType, // smallint (enum'dan gelen kod)
      },
    );
    final data = response.data!;
    final wallet = Map<String, dynamic>.from(data['wallet'] as Map);
    return WalletAccount.fromJson(wallet);
  }
}
