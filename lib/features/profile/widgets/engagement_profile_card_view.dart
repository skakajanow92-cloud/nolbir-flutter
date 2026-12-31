import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/widgets/dm_chat_dialog.dart';
import '../../../models/feed_card/feed_card.dart';
import '../../../models/engagement.dart';
import '../../../core/camera/camera_models.dart';
import '../../capture/widgets/capture_screen.dart';
import '../../../core/widgets/page_aware_scroll_view.dart';
import '../../../core/utils/formatters.dart';
import '../application/profile_providers.dart';
import '../application/social_providers.dart';

/// Etkileşim Analizi Profili — yedinci profil modülü.
///
/// TASARIM NOTU: Bu modül somut varlıklar (hesap, poliçe, bilet, mekan...)
/// değil, sayısal bir özet + iki liste (referanslar, en çok tartışılan
/// gönderiler) gösteriyor. Food modülündeki gibi tek ekrana sığmayabilecek
/// içerik olduğu için dikey `SingleChildScrollView` kullanıldı.
///
/// Modül vurgu rengi: koyu petrol-teal — önceki altı modülden (bordo/
/// zümrüt/indigo/amber/mor/hardal) ayrışan, "veri/analiz" hissi.
class EngagementProfileCardView extends StatelessWidget {
  final EngagementProfileCard card;

  const EngagementProfileCardView({super.key, required this.card});

  static const moduleAccent = Color(0xFF2E6E7A);
  static const _base = Color(0xFF0D1214);
  static const _baseEnd = Color(0xFF151C1E);

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final summary = card.summary;

    return SizedBox(
      width: size.width,
      height: size.height,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_base, _baseEnd],
          ),
        ),
        child: SafeArea(
          child: PageAwareScrollView(
            padding: const EdgeInsets.only(bottom: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: _Header(summary: summary),
                ),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor:
                                EngagementProfileCardView.moduleAccent,
                            side: BorderSide(
                              color: EngagementProfileCardView.moduleAccent
                                  .withValues(alpha: 0.5),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          icon: const Icon(Icons.people_outline, size: 18),
                          label: const Text("Kullanıcıları Keşfet"),
                          onPressed: () => _openDiscoverDialog(context),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor:
                                EngagementProfileCardView.moduleAccent,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          icon: const Icon(
                            Icons.add_a_photo_outlined,
                            size: 18,
                          ),
                          label: const Text("Paylaşım Yap"),
                          onPressed: () => _openShareDialog(context),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: _StatsGrid(summary: summary),
                ),
                const SizedBox(height: 24),
                _SectionLabel(
                  text: "Referanslar & Tavsiyeler (${card.referrals.length})",
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 128,
                  child: card.referrals.isEmpty
                      ? const _EmptyHint(text: "Henüz referans/tavsiye yok")
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          scrollDirection: Axis.horizontal,
                          itemCount: card.referrals.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 12),
                          itemBuilder: (_, i) =>
                              _ReferralMiniCard(referral: card.referrals[i]),
                        ),
                ),
                const SizedBox(height: 24),
                _SectionLabel(
                  text:
                      "En Çok Tartışılan Gönderiler (${card.topDiscussions.length})",
                ),
                // Mevcut build içinde, topDiscussions bölümünden sonra:
                const SizedBox(height: 24),
                _SectionLabel(
                  text: "Takip Önerileri (${card.suggestedFollows.length})",
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 108,
                  child: card.suggestedFollows.isEmpty
                      ? const _EmptyHint(
                          text:
                              "Henüz öneri yok — takip ettikçe öneriler gelir",
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          scrollDirection: Axis.horizontal,
                          itemCount: card.suggestedFollows.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 12),
                          itemBuilder: (_, i) => _SuggestedFollowMiniCard(
                            follow: card.suggestedFollows[i],
                          ),
                        ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 140,
                  child: card.topDiscussions.isEmpty
                      ? const _EmptyHint(text: "Henüz yorum/tartışma yok")
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          scrollDirection: Axis.horizontal,
                          itemCount: card.topDiscussions.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 12),
                          itemBuilder: (_, i) => _DiscussionMiniCard(
                            discussion: card.topDiscussions[i],
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final EngagementSummary summary;
  const _Header({required this.summary});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(
              Icons.insights_outlined,
              color: EngagementProfileCardView.moduleAccent,
              size: 20,
            ),
            SizedBox(width: 8),
            Text(
              "Etkileşim",
              style: TextStyle(color: Colors.white54, fontSize: 14),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              "${summary.followerCount}",
              style: const TextStyle(
                color: Colors.white,
                fontSize: 30,
                fontWeight: FontWeight.w700,
                height: 1.1,
              ),
            ),
            const SizedBox(width: 6),
            const Padding(
              padding: EdgeInsets.only(bottom: 5),
              child: Text(
                "takipçi",
                style: TextStyle(color: Colors.white38, fontSize: 13),
              ),
            ),
            const SizedBox(width: 16),
            Text(
              "${summary.followingCount}",
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 6),
            const Padding(
              padding: EdgeInsets.only(bottom: 3),
              child: Text(
                "takip",
                style: TextStyle(color: Colors.white38, fontSize: 13),
              ),
            ),
            const SizedBox(width: 16),
            Text(
              "${summary.totalPosts}",
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 6),
            const Padding(
              padding: EdgeInsets.only(bottom: 3),
              child: Text(
                "gönderi",
                style: TextStyle(color: Colors.white38, fontSize: 13),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _StatsGrid extends StatelessWidget {
  final EngagementSummary summary;
  const _StatsGrid({required this.summary});

  @override
  Widget build(BuildContext context) {
    final stats = <(String, String)>[
      ("Gönderi", "${summary.totalPosts}"),
      ("İzlenim", formatCompactCount(summary.totalImpressions)),
      ("Yorum", "${summary.totalComments}"),
      ("Tartışma", "${summary.totalReplies}"),
      ("Referans", "${summary.totalReferrals}"),
    ];

    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: stats.map((s) => _StatChip(label: s.$1, value: s.$2)).toList(),
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final String value;
  const _StatChip({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 96,
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        color: EngagementProfileCardView.moduleAccent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: EngagementProfileCardView.moduleAccent.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel({required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white70,
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  final String text;
  const _EmptyHint({required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          text,
          style: const TextStyle(color: Colors.white38, fontSize: 13),
        ),
      ),
    );
  }
}

class _ReferralMiniCard extends StatelessWidget {
  final ReferralMention referral;
  const _ReferralMiniCard({required this.referral});

  @override
  Widget build(BuildContext context) {
    final color = _personColor(referral.fromUsername);

    return Container(
      width: 190,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(_iconFor(referral.type), color: color, size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  "@${referral.fromUsername}",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            referral.type.label,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (referral.note != null) ...[
            const SizedBox(height: 6),
            Text(
              referral.note!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
          const Spacer(),
          Text(
            formatDate(referral.date),
            style: const TextStyle(color: Colors.white38, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _DiscussionMiniCard extends StatelessWidget {
  final PostDiscussion discussion;
  const _DiscussionMiniCard({required this.discussion});

  @override
  Widget build(BuildContext context) {
    final color = _personColor(discussion.postCaption);

    return Container(
      width: 210,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            discussion.postCaption,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 14,
            ),
          ),
          const Spacer(),
          Row(
            children: [
              Icon(Icons.mode_comment_outlined, color: color, size: 14),
              const SizedBox(width: 4),
              Text(
                "${discussion.commentCount} yorum",
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(Icons.forum_outlined, color: color, size: 14),
              const SizedBox(width: 4),
              Text(
                "${discussion.replyCount} tartışma",
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            "${formatCompactCount(discussion.impressionCount)} izlenim",
            style: const TextStyle(color: Colors.white38, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

IconData _iconFor(ReferralType type) => switch (type) {
  ReferralType.mention => Icons.alternate_email,
  ReferralType.recommendation => Icons.thumb_up_outlined,
  ReferralType.share => Icons.ios_share,
};

// Kişi/gönderi başına sabit, elle seçilmiş uyumlu bir palet (bkz. diğer
// modüllerdeki aynı yaklaşım).
const _personPalette = <Color>[
  Color(0xFF255A5F),
  Color(0xFF3E4A5A),
  Color(0xFF2E5A4A),
  Color(0xFF3E5A57),
];

Color _personColor(String seed) {
  final index = seed.hashCode.abs() % _personPalette.length;
  return _personPalette[index];
}

class _SuggestedFollowMiniCard extends StatelessWidget {
  final SuggestedFollow follow;
  const _SuggestedFollowMiniCard({required this.follow});

  @override
  Widget build(BuildContext context) {
    final color = _personColor(follow.userName);

    return Container(
      width: 170,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.person_add_outlined, color: color, size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  "@${follow.userName}",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            follow.sourceCount == 1
                ? "1 ortak kaynak takip ediyor"
                : "${follow.sourceCount} ortak kaynak takip ediyor",
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
          const Spacer(),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: color,
                padding: const EdgeInsets.symmetric(vertical: 6),
                minimumSize: const Size(0, 28),
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: () {
                // Şimdilik buton gösteriliyor, aksiyon ileride bağlanacak
              },
              child: const Text("Takip Et"),
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            icon: const Icon(
              Icons.chat_bubble_outline,
              color: Colors.white70,
              size: 16,
            ),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => DmChatDialog(
                threadType: 2, // COLD_DM
                recipientUserId: follow.userId,
                recipientName: '@${follow.userName}',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _openDiscoverDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => const _DiscoverUsersDialog(),
  );
}

class _DiscoverUsersDialog extends ConsumerWidget {
  const _DiscoverUsersDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final usersAsync = ref.watch(discoverUsersProvider);

    return Dialog(
      backgroundColor: const Color(0xFF151C1E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 520, maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Başlık
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.people_outline,
                    color: EngagementProfileCardView.moduleAccent,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      "Kullanıcıları Keşfet",
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white54),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(color: Colors.white12, height: 1),
            // İçerik
            Expanded(
              child: usersAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      "Kullanıcılar alınamadı: $e",
                      style: const TextStyle(
                        color: Colors.redAccent,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
                data: (users) {
                  if (users.isEmpty) {
                    return const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          "Şu an keşfedilecek kullanıcı yok.",
                          style: TextStyle(color: Colors.white54, fontSize: 13),
                        ),
                      ),
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: users.length,
                    separatorBuilder: (_, _) =>
                        const Divider(color: Colors.white12, height: 1),
                    itemBuilder: (_, i) => _DiscoverUserRow(user: users[i]),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DiscoverUserRow extends ConsumerStatefulWidget {
  final DiscoverUser user;
  const _DiscoverUserRow({required this.user});

  @override
  ConsumerState<_DiscoverUserRow> createState() => _DiscoverUserRowState();
}

class _DiscoverUserRowState extends ConsumerState<_DiscoverUserRow> {
  bool _following = false;
  bool _loading = false;

  Future<void> _follow() async {
    setState(() => _loading = true);
    try {
      await ref.read(socialRepositoryProvider).followUser(widget.user.userId);
      setState(() => _following = true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("Takip edilemedi: $e")));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.user;
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: EngagementProfileCardView.moduleAccent.withValues(
          alpha: 0.2,
        ),
        child: Text(
          (u.userName.isNotEmpty ? u.userName[0] : "?").toUpperCase(),
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      title: Text(
        u.fullName ?? "@${u.userName}",
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        "@${u.userName} · ${u.postCount} gönderi · ${u.followerCount} takipçi",
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white54, fontSize: 11),
      ),
      trailing: _following
          ? const Icon(Icons.check_circle, color: Colors.greenAccent, size: 20)
          : Expanded(
              child: Row(
                children: [
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: EngagementProfileCardView.moduleAccent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      minimumSize: const Size(0, 32),
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onPressed: _loading ? null : _follow,
                    child: _loading
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text("Takip Et"),
                  ),
                  SizedBox(width: 8),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: EngagementProfileCardView.moduleAccent,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    icon: const Icon(Icons.chat_bubble_outline, size: 16),
                    label: const Text("Mesaj At"),
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => DmChatDialog(
                        threadType: 2, // COLD_DM
                        recipientUserId: u.userId,
                        recipientName: u.userName.isNotEmpty
                            ? u.userName
                            : "Kullanıcı",
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

Future<void> _openShareDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => const _ShareDialog(),
  );
}

class _ShareDialog extends ConsumerStatefulWidget {
  const _ShareDialog();

  @override
  ConsumerState<_ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends ConsumerState<_ShareDialog> {
  int? _selectedType; // 0=post, 1=reel, 2=story
  final _captionController = TextEditingController();
  XFile? _selected;
  String? _selectedFileName;
  bool _submitting = false;

  @override
  void dispose() {
    _captionController.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: _selectedType == 1
          ? const ['mp4', 'webm'] // reel: video
          : const [
              'jpg',
              'jpeg',
              'png',
              'webp',
              'mp4',
              'webm',
            ], // post/story: image+video
    );
    if (file == null) return;
    final picked = kIsWeb
        ? XFile.fromData(await file.readAsBytes())
        : XFile(file.path!);
    if (!mounted) return;
    setState(() {
      _selected = picked;
      _selectedFileName = file.name;
    });
  }

  Future<void> _capture() async {
    final result = await openCaptureScreen(
      context,
      mode: switch (_selectedType) {
        0 => CaptureMode.photo,
        1 => CaptureMode.video,
        _ => CaptureMode.both,
      },
    );
    if (result == null || !mounted) return;
    setState(() {
      _selected = result.file;
      _selectedFileName = result.file.name;
    });
  }

  Future<void> _submit() async {
    if (_selectedType == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Paylaşım türü seçin")));
      return;
    }
    if (_selected == null || _selectedFileName == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Dosya seçin")));
      return;
    }
    setState(() => _submitting = true);
    try {
      final repo = ref.read(socialRepositoryProvider);
      if (_selectedType == 0) {
        await repo.createPost(
          images: [_selected!],
          fileNames: [_selectedFileName!],
          caption: _captionController.text.trim().isEmpty
              ? null
              : _captionController.text.trim(),
        );
      } else if (_selectedType == 1) {
        await repo.createReel(
          video: _selected!,
          fileName: _selectedFileName!,
          caption: _captionController.text.trim().isEmpty
              ? null
              : _captionController.text.trim(),
        );
      } else {
        await repo.createStory(
          media: _selected!,
          fileName: _selectedFileName!,
          caption: _captionController.text.trim().isEmpty
              ? null
              : _captionController.text.trim(),
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Paylaşım yapıldı")));
      // Engagement kartını yenile — /me tekrar çek
      ref.invalidate(profileFeedProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("Paylaşım başarısız: $e")));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF151C1E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.add_a_photo_outlined,
                    color: EngagementProfileCardView.moduleAccent,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      "Paylaşım Yap",
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white54),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // 3 tür seçimi
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(
                    value: 0,
                    label: Text("Post"),
                    icon: Icon(Icons.photo_library_outlined, size: 16),
                  ),
                  ButtonSegment(
                    value: 1,
                    label: Text("Reel"),
                    icon: Icon(Icons.videocam_outlined, size: 16),
                  ),
                  ButtonSegment(
                    value: 2,
                    label: Text("Story"),
                    icon: Icon(Icons.auto_stories_outlined, size: 16),
                  ),
                ],
                selected: _selectedType != null ? {_selectedType!} : {},
                emptySelectionAllowed: true,
                onSelectionChanged: (s) {
                  setState(() {
                    _selectedType = s.isEmpty ? null : s.first;
                    _selected = null;
                    _selectedFileName = null;
                  });
                },
              ),
              const SizedBox(height: 12),
              if (_selectedType != null) ...[
                TextField(
                  controller: _captionController,
                  style: const TextStyle(color: Colors.white),
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: "Açıklama (opsiyonel)",
                    labelStyle: TextStyle(color: Colors.white54),
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: EngagementProfileCardView.moduleAccent,
                    side: BorderSide(
                      color: EngagementProfileCardView.moduleAccent.withValues(
                        alpha: 0.5,
                      ),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: const Icon(Icons.upload_file_outlined, size: 18),
                  label: Text(_selectedFileName ?? "Dosya Seç"),
                  onPressed: _pickFile,
                ),
                if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                  TextButton.icon(
                    icon: const Icon(Icons.photo_camera, size: 18),
                    label: const Text("Kamera"),
                    onPressed: _submitting ? null : _capture,
                  ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: EngagementProfileCardView.moduleAccent,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: _submitting ? null : _submit,
                child: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text("Paylaş"),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
