import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:nolbir/core/network/api_exception.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../core/cart/profile_module_order.dart';
import '../../../core/network/api_auth_context.dart';
import '../../../data/repositories/profile_repository.dart';
import '../../../models/feed_card/feed_card.dart';
import '../../../models/user_roles.dart';
import '../../../models/wallet.dart';
import '../../auth/application/auth_providers.dart';
import '../../cart/application/cart_providers.dart';

part 'profile_providers.g.dart';

@riverpod
ProfileRepository profileRepository(Ref ref) {
  return DioProfileRepository();
}

@riverpod
class ProfileFeed extends _$ProfileFeed {
  @override
  Future<List<FeedCard>> build() async {
    final isUser = ref.watch(isUserProvider);
    if (!isUser) return [];
    final repo = ref.watch(profileRepositoryProvider);
    Map<String, dynamic> me;

    try {
      me = await repo.fetchMe();
      debugPrint("🔵 /me cevabı: ${jsonEncode(me)}");
    } on ApiException catch (e) {
      if (e.statusCode == 401) {
        // Token geçersiz — oturumu kapat, login formuna dön
        await ref.read(isUserProvider.notifier).logout();
        return [];
      }
      rethrow;
    }

    final fullName = (me['full_name'] as String?) ?? '';
    final parts = fullName.trim().isEmpty
        ? <String>[]
        : fullName.trim().split(' ');
    final firstName = parts.isNotEmpty ? parts.first : '';
    final lastName = parts.length > 1 ? parts.sublist(1).join(' ') : '';
    final profile = me['profile'] is Map
        ? Map<String, dynamic>.from(me['profile'] as Map)
        : <String, dynamic>{};

    final headerCard = ProfileHeaderCard(
      id: "profile_header_${me['id'] ?? 'me'}",
      username: (me['user_name'] as String?) ?? '',
      email: (me['email'] as String?) ?? '',
      phoneNo: (me['phone_no'] as String?) ?? '',
      isActive: (me['is_active'] as bool?) ?? true,
      isPrivate: (me['is_private'] as bool?) ?? false,
      avatarUrl: (profile['avatar_url'] as String?) ?? '',
      bio: (profile['bio'] as String?) ?? '',
      firstName: firstName,
      lastName: lastName,
      country: (me['nationality_country'] as String?) ?? '',
      gender: (me['gender'] as String?) ?? '',
      birthDate: (me['birth_date'] as String?) ?? '',
      followerCount: 0,
      roles: me['roles'] is Map
          ? UserRoles.fromJson(Map<String, dynamic>.from(me['roles'] as Map))
          : const UserRoles(),
    );

    // Kullanıcının rollerini al
    final roles = headerCard.roles;

    // Moderatör paneli kartı — sadece yetkili kullanıcılara
    final moderationCard =
        (roles.flags.isModerator ||
            roles.flags.isPlatformAdmin ||
            roles.flags.canVerifyUsers)
        ? ModerationPanelCard(
            id: "moderation_panel",
            canContentModerate: roles.flags.isContentModerator,
            canFinancialModerate: roles.flags.isFinancialModerator,
            isPlatformAdmin: roles.flags.isPlatformAdmin,
            // pendingCount: ilk yüklemede bilinmiyor — view provider'dan alır
          )
        : null;

    // --- Gerçek cüzdanlar (backend /me -> user.wallets) ---
    final walletsRaw = (me['wallets'] as List?) ?? const [];
    final liveWallets = walletsRaw
        .whereType<Map>()
        .map((w) => WalletAccount.fromJson(Map<String, dynamic>.from(w)))
        .toList();

    final walletCard = WalletProfileCard(
      id: "wallet1", // ProfileModuleOrder'daki id sabit
      accounts: const [], // mock kaldırıldı — ileride backend'den
      creditCards: const [], // mock kaldırıldı — ileride backend'den
      wallets: liveWallets, // gerçek cüzdanlar
    );

    // 2) Diğer modül kartları (geçici: mock) — backend'de modül profilleri
    //    eklenene kadar mock'tan gelsin, header'ı hariç tut.
    final mockCards = await repo.fetchProfileFeed("current_user");
    final nonHeaderCards = mockCards
        .where((c) => c is! ProfileHeaderCard && c is! WalletProfileCard)
        .toList();

    // 3) Sepet kartları
    final carts = await ref.watch(allCartsProvider.future);
    final cartCards = carts
        .map(
          (cart) => CartSummaryCard(
            id: "cart_${cart.cartType.id}",
            cartType: cart.cartType,
            itemCount: cart.itemCount,
            subtotal: cart.subtotal,
          ),
        )
        .toList();

    const verificationCard = VerificationProfileCard(id: "verification_center");
    const formationCard = InstitutionFormationCard(id: "institution_formation");
    const partnershipCard = PartnershipApplicationCard(
      id: "partnership_application",
    );
    const employmentCard = EmploymentApplicationCard(
      id: "employment_application",
    );

    final result = ProfileModuleOrder.sort([
      ?moderationCard,
      //if (moderationCard != null) moderationCard,
      headerCard,
      walletCard,
      ...nonHeaderCards,
      ...cartCards,
      verificationCard,
      formationCard,
      partnershipCard,
      employmentCard
    ]);
    return result;
  }

  WalletProfileCard _mergeWallet(WalletProfileCard card, WalletAccount w) {
    // ensureWallet idempotent — aynı cüzdanı dönebilir, id ile kontrol et
    final exists = card.wallets.any((x) => x.id == w.id);
    return WalletProfileCard(
      id: card.id,
      accounts: card.accounts,
      creditCards: card.creditCards,
      wallets: exists ? card.wallets : [...card.wallets, w],
    );
  }

  Future<WalletAccount> createWallet({
    required int currencyCode,
    required int walletType,
  }) async {
    final repo = ref.read(profileRepositoryProvider);
    final newWallet = await repo.createWallet(
      currencyCode: currencyCode,
      walletType: walletType,
    );

    final current = state.value ?? [];
    state = AsyncData([
      for (final c in current)
        if (c is WalletProfileCard) _mergeWallet(c, newWallet) else c,
    ]);
    return newWallet;
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
    await future;
  }

  Future<void> addPost(FeedCard post) async {
    final repo = ref.read(profileRepositoryProvider);
    await repo.addPost(post);
    final current = state.value ?? [];
    state = AsyncData([...current, post]);
  }

  /// "Temel Bilgiler" kartı düzenlendiğinde çağrılır (şimdilik yerel).
  void updateHeader(ProfileHeaderCard updated) {
    final current = state.value ?? [];
    state = AsyncData([
      for (final c in current) c is ProfileHeaderCard ? updated : c,
    ]);
  }

  /// Oturumu kapat: önce backend'e haber ver, sonra yerel kimlik bilgilerini
  /// temizle ve auth state'ini sıfırla (login formuna dönülür).
  Future<void> logout() async {
    final repo = ref.read(profileRepositoryProvider);
    try {
      await repo.logout();
    } on ApiException catch (e) {
      // Token zaten geçersizse (401) backend'e ulaşamasak da yerel temizlik
      // yapılmalı — kullanıcıyı oturumda tutmanın anlamı yok.
      if (e.statusCode != 401) rethrow;
    } finally {
      ApiAuthContext.clear(); // token + extraHeaders sıfırla
      await ref.read(isUserProvider.notifier).logout(); // auth state'i kapat
    }
  }
}
