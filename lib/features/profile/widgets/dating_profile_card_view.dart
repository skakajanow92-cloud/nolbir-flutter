import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/camera/camera_models.dart';
import '../../capture/widgets/capture_screen.dart';
import '../../../core/widgets/dm_chat_dialog.dart';
import '../../../models/feed_card/feed_card.dart';
import '../../../models/dating.dart';
import '../application/profile_providers.dart';
import '../application/social_providers.dart';

/// Tanışma/Eşleşme Profili — dokuzuncu profil modülü.
///
/// NOT: Bu kart Profil tab'ındaki diğer modüllerle aynı dikey akışta
/// gösteriliyor; sağa/sola kaydırmalı eşleşme ekranının kendisi burada
/// TANIMLANMIYOR — bu modül sadece o ekranda (ya da başka bir eşleşme
/// akışında) kullanılacak profil verisini taşıyor ve önizliyor.
///
/// Diğer modüllerin aksine tam ekran fotoğraf zemin + alt gradyan
/// overlay kullanıyor (tanışma/eşleşme kartı hissi için bilinçli tercih).
///
/// Modül vurgu rengi: doygun gül-kırmızısı — Konaklama modülünün soluk
/// mor tonundan (0xFF6B4258) bilerek ayrışan, daha canlı/tutkulu bir renk.
class DatingProfileCardView extends StatelessWidget {
  final DatingProfileCard card;

  const DatingProfileCardView({super.key, required this.card});

  static const moduleAccent = Color(0xFFB23A56);
  static const _base = Color(0xFF160E12);
  static const _baseEnd = Color(0xFF1F1418);

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final photoUrl = card.photoUrls.isNotEmpty ? card.photoUrls.first : null;

    return SizedBox(
      width: size.width,
      height: size.height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _PhotoBackground(photoUrl: photoUrl),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, Color(0xE6160E12)],
                stops: [0.35, 1.0],
              ),
            ),
          ),
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.favorite_outline,
                        color: moduleAccent,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        "Tanışma",
                        style: TextStyle(color: Colors.white54, fontSize: 14),
                      ),
                      const Spacer(),
                      _FriendCountChip(count: card.friendCount),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: moduleAccent,
                            side: BorderSide(
                              color: moduleAccent.withValues(alpha: 0.5),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                          icon: const Icon(Icons.people_outline, size: 16),
                          label: const Text("Arkadaşlar"),
                          onPressed: () => _openFriendsDialog(context),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: moduleAccent,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                          icon: const Icon(Icons.tune, size: 16),
                          label: const Text("Tercihleri Güncelle"),
                          onPressed: () =>
                              _openPreferencesDialog(context, card),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: moduleAccent,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                          icon: const Icon(
                            Icons.add_a_photo_outlined,
                            size: 16,
                          ),
                          label: const Text("Resim Ekle"),
                          onPressed: () => _openAddPhotoDialog(context),
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Text(
                    card.tagline.isNotEmpty
                        ? card.tagline
                        : "Henüz tanıtım yazısı yok",
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _PreferencePill(
                        icon: Icons.person_outline,
                        label: card.sexualOrientation.label,
                      ),
                      _PreferencePill(
                        icon: Icons.favorite_border,
                        label: card.relationshipGoal.label,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    "İlgi Alanları (${card.interests.length})",
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: card.interests.isEmpty
                      ? const Text(
                          "Henüz ilgi alanı eklenmedi",
                          style: TextStyle(color: Colors.white38, fontSize: 13),
                        )
                      : Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: card.interests
                              .map((t) => _InterestChip(tag: t))
                              .toList(),
                        ),
                ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FriendCountChip extends StatelessWidget {
  final int count;
  const _FriendCountChip({required this.count});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.people_outline,
            size: 14,
            color: DatingProfileCardView.moduleAccent,
          ),
          const SizedBox(width: 5),
          Text(
            "$count arkadaş",
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _PhotoBackground extends StatelessWidget {
  final String? photoUrl;
  const _PhotoBackground({required this.photoUrl});

  @override
  Widget build(BuildContext context) {
    if (photoUrl == null || photoUrl!.isEmpty) {
      return const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              DatingProfileCardView._base,
              DatingProfileCardView._baseEnd,
            ],
          ),
        ),
        child: Center(
          child: Icon(Icons.person_outline, color: Colors.white24, size: 88),
        ),
      );
    }
    return CachedNetworkImage(
      imageUrl: photoUrl!,
      fit: BoxFit.cover,
      memCacheWidth: 1080,
      placeholder: (_, _) => const Center(child: CircularProgressIndicator()),
      errorWidget: (_, _, _) => const Icon(Icons.broken_image),
    );
  }
}

class _PreferencePill extends StatelessWidget {
  final IconData icon;
  final String label;
  const _PreferencePill({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: DatingProfileCardView.moduleAccent),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _InterestChip extends StatelessWidget {
  final InterestTag tag;
  const _InterestChip({required this.tag});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: DatingProfileCardView.moduleAccent.withValues(alpha: 0.20),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: DatingProfileCardView.moduleAccent.withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(_iconFor(tag.category), size: 13, color: Colors.white70),
          const SizedBox(width: 6),
          Text(
            tag.label,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

IconData _iconFor(InterestCategory category) {
  if (category == InterestCategory.hobby) return Icons.palette_outlined;
  if (category == InterestCategory.sport) return Icons.sports_soccer_outlined;
  if (category == InterestCategory.artist) {
    return Icons.mic_external_on_outlined;
  }
  if (category == InterestCategory.movie) return Icons.movie_outlined;
  if (category == InterestCategory.game) return Icons.sports_esports_outlined;
  if (category == InterestCategory.book) return Icons.menu_book_outlined;
  if (category == InterestCategory.music) return Icons.music_note_outlined;
  return Icons.label_outline;
}

// ============================================================
// ARKADAŞLAR DİALOGU
// ============================================================
Future<void> _openFriendsDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => const _FriendsDialog(),
  );
}

class _FriendsDialog extends ConsumerWidget {
  const _FriendsDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Dialog(
      backgroundColor: const Color(0xFF151C1E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 520, maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.people_outline,
                    color: DatingProfileCardView.moduleAccent,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      "Arkadaşlar",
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
            Expanded(child: _FriendsList()),
          ],
        ),
      ),
    );
  }
}

class _FriendsList extends ConsumerStatefulWidget {
  @override
  ConsumerState<_FriendsList> createState() => _FriendsListState();
}

class _FriendsListState extends ConsumerState<_FriendsList> {
  final List<Map<String, dynamic>> _friends = [];
  String? _cursor;
  bool _hasMore = true;
  bool _loading = false;
  bool _initialLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading || !_hasMore) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final repo = ref.read(socialRepositoryProvider);
      final items = await repo.listFriends(limit: 20, cursor: _cursor);
      if (!mounted) return;
      setState(() {
        _friends.addAll(items);
        _hasMore = items.length >= 20;
        _loading = false;
        _initialLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
        _initialLoading = false;
      });
    }
  }

  Future<void> _unfriend(int userId) async {
    try {
      final repo = ref.read(socialRepositoryProvider);
      await repo.unfriendUser(userId);
      if (!mounted) return;
      setState(() {
        _friends.removeWhere(
          (f) => (f['friend_user_id'] as num).toInt() == userId,
        );
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Arkadaşlıktan çıkılamadı: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_initialLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Arkadaşlar alınamadı: $_error',
            style: const TextStyle(color: Colors.redAccent, fontSize: 12),
          ),
        ),
      );
    }
    if (_friends.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Henüz arkadaş yok.',
            style: TextStyle(color: Colors.white54, fontSize: 13),
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: _friends.length,
      separatorBuilder: (_, _) =>
          const Divider(color: Colors.white12, height: 1),
      itemBuilder: (_, i) {
        final f = _friends[i];
        final userId = (f['friend_user_id'] as num).toInt();
        final userName = f['user_name'] as String? ?? '';
        final fullName = f['full_name'] as String? ?? '';
        return ListTile(
          leading: CircleAvatar(
            backgroundColor: DatingProfileCardView.moduleAccent.withValues(
              alpha: 0.2,
            ),
            child: Text(
              (userName.isNotEmpty ? userName[0] : '?').toUpperCase(),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          title: Text(
            fullName.isNotEmpty ? fullName : '@$userName',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            '@$userName',
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(
                  Icons.chat_bubble_outline,
                  color: Colors.white70,
                  size: 18,
                ),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => DmChatDialog(
                    threadType: 3, // FRIEND_DM
                    recipientUserId: userId,
                    recipientName: fullName.isNotEmpty
                        ? fullName
                        : '@$userName',
                  ),
                ),
              ),
              TextButton(
                onPressed: () => _unfriend(userId),
                child: const Text(
                  'Çıkar',
                  style: TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ============================================================
// TERCİHLERİ GÜNCELLE DİALOGU
// ============================================================
Future<void> _openPreferencesDialog(
  BuildContext context,
  DatingProfileCard card,
) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => _PreferencesDialog(card: card),
  );
}

class _PreferencesDialog extends ConsumerStatefulWidget {
  final DatingProfileCard card;
  const _PreferencesDialog({required this.card});

  @override
  ConsumerState<_PreferencesDialog> createState() => _PreferencesDialogState();
}

class _PreferencesDialogState extends ConsumerState<_PreferencesDialog> {
  final _bioController = TextEditingController();
  final _taglineController = TextEditingController();
  SexualOrientation _orientation = SexualOrientation.preferNotToSay;
  RelationshipGoal _goal = RelationshipGoal.longTerm;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _orientation = widget.card.sexualOrientation;
    _goal = widget.card.relationshipGoal;
  }

  @override
  void dispose() {
    _bioController.dispose();
    _taglineController.dispose();
    super.dispose();
  }

  String _toEnumLabel(String camel) => camel
      .replaceAllMapped(RegExp(r'[A-Z]'), (m) => '_${m.group(0)!}')
      .toUpperCase();

  Future<void> _submit() async {
    setState(() => _submitting = true);
    try {
      final repo = ref.read(socialRepositoryProvider);
      await repo.updateProfileExtra({
        'tagline': _taglineController.text.trim(),
        'sexual_orientation': _toEnumLabel(_orientation.name),
        'relationship_goal': _toEnumLabel(_goal.name),
      });
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Tercihler güncellendi')));
      ref.invalidate(profileFeedProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Güncellenemedi: $e')));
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
                    Icons.tune,
                    color: DatingProfileCardView.moduleAccent,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      "Tercihleri Güncelle",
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
              TextField(
                controller: _taglineController,
                style: const TextStyle(color: Colors.white),
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: "Tanıtım yazısı",
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                "Cinsel yönelim",
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: SexualOrientation.values
                    .map(
                      (o) => ChoiceChip(
                        label: Text(o.label),
                        selected: _orientation == o,
                        selectedColor: DatingProfileCardView.moduleAccent
                            .withValues(alpha: 0.3),
                        backgroundColor: Colors.white.withValues(alpha: 0.05),
                        labelStyle: const TextStyle(color: Colors.white),
                        onSelected: (_) => setState(() => _orientation = o),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 12),
              const Text(
                "Aranan ilişki",
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: RelationshipGoal.values
                    .map(
                      (g) => ChoiceChip(
                        label: Text(g.label),
                        selected: _goal == g,
                        selectedColor: DatingProfileCardView.moduleAccent
                            .withValues(alpha: 0.3),
                        backgroundColor: Colors.white.withValues(alpha: 0.05),
                        labelStyle: const TextStyle(color: Colors.white),
                        onSelected: (_) => setState(() => _goal = g),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: DatingProfileCardView.moduleAccent,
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
                    : const Text("Kaydet"),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================
// RESİM EKLE DİALOGU
// ============================================================
Future<void> _openAddPhotoDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => const _AddPhotoDialog(),
  );
}

class _AddPhotoDialog extends ConsumerStatefulWidget {
  const _AddPhotoDialog();

  @override
  ConsumerState<_AddPhotoDialog> createState() => _AddPhotoDialogState();
}

class _AddPhotoDialogState extends ConsumerState<_AddPhotoDialog> {
  Uint8List? _bytes;
  String? _fileName;
  final _captionController = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _captionController.dispose();
    super.dispose();
  }

  Future<void> _capture() async {
    final result = await openCaptureScreen(context, mode: CaptureMode.photo);
    if (result == null) return;
    final bytes = await result.file.readAsBytes();
    if (!mounted) return;
    setState(() {
      _bytes = bytes;
      _fileName = result.file.name;
    });
  }

  Future<void> _pickFile() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
    );
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    setState(() {
      _bytes = bytes;
      _fileName = file.name;
    });
  }

  Future<void> _submit() async {
    if (_bytes == null || _fileName == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Dosya seçin')));
      return;
    }
    setState(() => _submitting = true);
    try {
      final repo = ref.read(socialRepositoryProvider);
      await repo.addGalleryPhoto(
        photoBytes: _bytes!,
        fileName: _fileName!,
        caption: _captionController.text.trim().isEmpty
            ? null
            : _captionController.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Fotoğraf eklendi')));
      ref.invalidate(profileFeedProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Eklenemedi: $e')));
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
                    color: DatingProfileCardView.moduleAccent,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      "Resim Ekle",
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
              TextField(
                controller: _captionController,
                style: const TextStyle(color: Colors.white),
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: "Açıklama (opsiyonel)",
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: DatingProfileCardView.moduleAccent,
                  side: BorderSide(
                    color: DatingProfileCardView.moduleAccent.withValues(
                      alpha: 0.5,
                    ),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: const Icon(Icons.upload_file_outlined, size: 18),
                label: Text(_fileName ?? 'Dosya Seç'),
                onPressed: _pickFile,
              ),
              if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                TextButton.icon(
                  icon: const Icon(Icons.photo_camera, size: 18),
                  label: const Text('Kamera'),
                  onPressed: _submitting ? null : _capture,
                ),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: DatingProfileCardView.moduleAccent,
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
                    : const Text("Yükle"),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
