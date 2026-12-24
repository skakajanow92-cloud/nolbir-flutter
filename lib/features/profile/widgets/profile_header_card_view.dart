import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/widgets/card_shell.dart';
import '../../../models/feed_card/feed_card.dart';
import '../application/profile_providers.dart';
import 'edit_profile_sheet.dart';

/// Kullanıcının "Temel Bilgiler" kimlik kartı — profil akışının ilk modülü.
///
/// TASARIM NOTU: Uygulamanın geri kalanı (video/ürün kartları) canlı,
/// doygun renkler kullanıyor. Bu kart bilinçli olarak sakin, tek bir vurgu
/// rengiyle (derin bordo — kimlik/güven hissi) ayrışıyor; bilgi yoğun ama
/// gösterişsiz. İleride eklenecek diğer profil modülleri (bankacılık,
/// sağlık, seyahat...) kendi vurgu renklerini seçecek — böylece kullanıcı
/// akışta kaydırırken hangi modülde olduğunu renk üzerinden de hisseder.
class ProfileHeaderCardView extends ConsumerWidget {
  final ProfileHeaderCard card;

  const ProfileHeaderCardView({super.key, required this.card});

  static const accent = Color(0xFF7C3B4D);
  static const _base = Color(0xFF121014);
  static const _baseEnd = Color(0xFF1B1720);

  void _openEditSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _baseEnd,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => EditProfileSheet(card: card),
    );
  }

  Future<void> _confirmLogout(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _baseEnd,
        title: const Text("Çıkış yap", style: TextStyle(color: Colors.white)),
        content: const Text(
          "Oturumunuzu kapatmak istediğinize emin misiniz?",
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Vazgeç"),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: accent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Çıkış Yap"),
          ),
        ],
      ),
    );
    if (ok != true) return;

    try {
      await ref.read(profileFeedProvider.notifier).logout();
    } on ApiException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CardShell(
      background: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_base, _baseEnd],
          ),
        ),
        child: Center(
          child: _Avatar(url: card.avatarUrl, initials: _initials(card)),
        ),
      ),
      bottomContent: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            card.fullName,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 26,
              height: 1.1,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            "Kullanici Adi: @${card.username}",
            style: const TextStyle(color: Colors.white54, fontSize: 14),
          ),
          const SizedBox(height: 2),
          Text(
            "E-posta Adresi: ${card.email}",
            style: const TextStyle(color: Colors.white54, fontSize: 14),
          ),
          const SizedBox(height: 2),
          Text(
            "Telefon Numarasi: ${card.phoneNo}",
            style: const TextStyle(color: Colors.white54, fontSize: 14),
          ),
          const SizedBox(height: 2),
          Text(
            "Dogum Gunu: ${card.birthDate}",
            style: const TextStyle(color: Colors.white54, fontSize: 14),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (card.country.isNotEmpty)
                _InfoChip(
                  icon: Icon(Icons.public, color: Colors.blueAccent),
                  label: card.country,
                ),
              if (card.gender.isNotEmpty)
                _InfoChip(
                  icon: Icon(Icons.person_outline, color: Colors.deepPurple),
                  label: card.gender,
                ),
              _InfoChip(
                icon: Icon(
                  card.isActive == true ? Icons.verified_user : Icons.block,
                  color: card.isActive == true ? Colors.green : Colors.red,
                ),
                label: card.isActive == true ? "ACTIVE" : "PASSIVE",
              ),
              _InfoChip(
                icon: Icon(
                  card.isPrivate == true ? Icons.lock : Icons.public,
                  color: Colors.blue,
                ),
                label: card.isPrivate == true ? "PRIVATE" : "PUBLIC",
              ),
            ],
          ),
          if (card.bio.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              card.bio,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 14,
                height: 1.4,
              ),
            ),
          ],
          const SizedBox(height: 14),
        ],
      ),
      actions: [
        CardActionButton(
          icon: Icons.edit_outlined,
          label: "Düzenle",
          onTap: () => _openEditSheet(context),
        ),
        CardActionButton(
          icon: Icons.settings_outlined,
          label: "Ayarlar",
          onTap: () {},
        ),
        CardActionButton(
          icon: Icons.logout,
          onTap: () => _confirmLogout(context, ref),
        ),
      ],
    );
  }

  String _initials(ProfileHeaderCard card) {
    final f = card.firstName.isNotEmpty ? card.firstName[0] : "";
    final l = card.lastName.isNotEmpty ? card.lastName[0] : "";
    final initials = "$f$l".toUpperCase();
    return initials.isNotEmpty ? initials : "?";
  }
}

class _Avatar extends StatelessWidget {
  final String url;
  final String initials;

  const _Avatar({required this.url, required this.initials});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 104,
      height: 104,
      padding: const EdgeInsets.all(3),
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: [ProfileHeaderCardView.accent, Color(0xFFB5768A)],
        ),
      ),
      child: Container(
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          color: Color(0xFF1B1720),
        ),
        alignment: Alignment.center,
        child: url.isEmpty
            ? Text(
                initials,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 32,
                  fontWeight: FontWeight.w600,
                ),
              )
            : ClipOval(
                child: Image.network(
                  url,
                  width: 98,
                  height: 98,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Text(
                    initials,
                    style: const TextStyle(color: Colors.white70, fontSize: 32),
                  ),
                ),
              ),
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  final Widget icon;
  final String label;

  const _InfoChip({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon,
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ],
      ),
    );
  }
}
