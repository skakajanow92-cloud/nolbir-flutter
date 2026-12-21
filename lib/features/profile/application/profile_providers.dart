import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../core/cart/profile_module_order.dart';
import '../../../data/repositories/profile_repository.dart';
import '../../../models/feed_card/feed_card.dart';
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
    final repo = ref.watch(profileRepositoryProvider);

    // 1) Kapsamlı profil (backend /api/v1/auth/me)
    final me = await repo.fetchMe();

    final fullName = (me['full_name'] as String?) ?? '';
    final parts = fullName.trim().isEmpty ? <String>[] : fullName.trim().split(' ');
    final firstName = parts.isNotEmpty ? parts.first : '';
    final lastName = parts.length > 1 ? parts.sublist(1).join(' ') : '';
    final profile = me['profile'] is Map
        ? Map<String, dynamic>.from(me['profile'] as Map)
        : <String, dynamic>{};

    final headerCard = ProfileHeaderCard(
      id: "profile_header_${me['id'] ?? 'me'}",
      username: (me['user_name'] as String?) ?? '',
      avatarUrl: (profile['avatar_url'] as String?) ?? '',
      bio: (profile['bio'] as String?) ?? '',
      firstName: firstName,
      lastName: lastName,
      country: (me['nationality_country'] as String?) ?? '',
      gender: (me['gender'] as String?) ?? '',
      followerCount: 0,
    );

    // 2) Diğer modül kartları (geçici: mock) — backend'de modül profilleri
    //    eklenene kadar mock'tan gelsin, header'ı hariç tut.
    final mockCards = await repo.fetchProfileFeed("current_user");
    final nonHeaderCards = mockCards.where((c) => c is! ProfileHeaderCard).toList();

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

    const shareholderCard = ShareholderApplicationCard(
      id: "shareholder_application_status",
    );
    const adminCard = AdminApplicationCard(id: "admin_application_status");
    const verificationCard = VerificationProfileCard(id: "verification_center");

    final result = ProfileModuleOrder.sort([
      headerCard,
      ...nonHeaderCards,
      ...cartCards,
      verificationCard,
      shareholderCard,
      adminCard,
    ]);
    return result;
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
}