import 'base.dart';

/// Profil akışındaki moderatör paneli kartı. Sadece `can_verify_users`
/// (veya `is_moderator`) olan kullanıcılara `ProfileFeed` tarafından
/// eklenir — bu yüzden `ProfileFeed.build()` içinde koşullu olarak
/// listeye konur.
///
/// Kartın kendisi sadece "Moderatör Paneli" başlığı + bekleyen sayısı
/// gösterir; detay ekranı ayrı bir route (ModerationHomeView).
class ModerationPanelCard extends FeedCard {
  /// Bekleyen başvuru sayısı — kartta badge olarak gösterilir.
  final int pendingCount;

  /// Kullanıcının moderatör tipi (content / financial / platform admin).
  /// Kartta hangi sekmelerin gösterileceğini belirlemek için.
  final bool canContentModerate;
  final bool canFinancialModerate;
  final bool isPlatformAdmin;

  const ModerationPanelCard({
    required String id,
    this.pendingCount = 0,
    this.canContentModerate = false,
    this.canFinancialModerate = false,
    this.isPlatformAdmin = false,
  }) : super(id);
}