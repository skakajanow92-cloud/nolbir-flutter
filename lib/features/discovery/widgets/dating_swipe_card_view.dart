import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../models/product_card/dating_swipe_card.dart';
import '../../auth/application/auth_providers.dart';
import '../../profile/application/social_providers.dart';
import 'dating_profile_detail_dialog.dart';

class DatingSwipeCardView extends ConsumerStatefulWidget {
  final DatingSwipeCard card;

  const DatingSwipeCardView({super.key, required this.card});

  @override
  ConsumerState<DatingSwipeCardView> createState() =>
      _DatingSwipeCardViewState();
}

class _DatingSwipeCardViewState extends ConsumerState<DatingSwipeCardView> {
  static const accent = Color(0xFFFF5864);
  static const _base = Color(0xFF17121A);
  static const _baseEnd = Color(0xFF201525);

  final List<DatingProfile> _queue = [];
  String? _cursor;
  bool _hasMore = true;
  bool _loading = false;
  bool _initialLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadCandidates();
  }

  Future<void> _loadCandidates() async {
    if (_loading || !_hasMore) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final repo = ref.read(socialRepositoryProvider);
      final out = await repo.getSwipeCandidates(limit: 20, cursor: _cursor);
      final items = (out['items'] as List?) ?? const [];
      final profiles = items
          .whereType<Map>()
          .map((m) => DatingProfile.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      if (!mounted) return;
      setState(() {
        _queue.addAll(profiles);
        _cursor = out['next_cursor'] as String?;
        _hasMore = out['has_more'] == true;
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

  Future<void> _respond(DatingProfile profile, bool liked) async {
    setState(() => _queue.removeAt(0));
    if (_queue.length < 3 && _hasMore && !_loading) {
      _loadCandidates();
    }
    try {
      final repo = ref.read(socialRepositoryProvider);
      final out = await repo.swipeUser(
        targetUserId: profile.id,
        action: liked ? 0 : 1,
      );
      if (!mounted) return;
      if (out['matched'] == true) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Eşleşme!')));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Swipe kaydedilemedi: $e')));
    }
  }

  void _openProfileDetail(DatingProfile profile) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DatingProfileDetailDialog(profile: profile),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isUser = ref.watch(isUserProvider);
    if (!isUser) {
      return const _LoginRequiredView(
        message: "Tanışma sayfasını görmek için giriş yapın.",
      );
    }
    final profile = _queue.isNotEmpty ? _queue.first : null;
    return SizedBox.expand(
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_base, _baseEnd],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (profile != null)
                      GestureDetector(
                        onTap: () => _openProfileDetail(profile),
                        child: _TopAvatar(profile: profile),
                      ),
                  ],
                ),
              ),
              Expanded(child: _buildBody(profile)),
              if (profile != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _SwipeButton(
                        icon: Icons.close,
                        color: Colors.redAccent,
                        size: 54,
                        onTap: () => _respond(profile, false),
                      ),
                      const SizedBox(width: 20),
                      _SwipeButton(
                        icon: Icons.favorite,
                        color: accent,
                        size: 54,
                        onTap: () => _respond(profile, true),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(DatingProfile? profile) {
    if (_initialLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () {
                setState(() {
                  _initialLoading = true;
                  _error = null;
                });
                _loadCandidates();
              },
              child: const Text('Tekrar dene'),
            ),
          ],
        ),
      );
    }
    if (profile == null) {
      return const Center(
        child: Text(
          'Gösterilecek profil kalmadı',
          style: TextStyle(color: Colors.white54),
        ),
      );
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: _ProfileCard(
        key: ValueKey(profile.id),
        profile: profile,
        onTapAvatar: () => _openProfileDetail(profile),
      ),
    );
  }
}

class _TopAvatar extends StatelessWidget {
  final DatingProfile profile;
  const _TopAvatar({required this.profile});

  @override
  Widget build(BuildContext context) {
    final url = profile.primaryPhotoUrl;
    return CircleAvatar(
      radius: 20,
      backgroundColor: Colors.white.withValues(alpha: 0.08),
      child: url.isEmpty
          ? const Icon(Icons.person_outline, color: Colors.white54, size: 20)
          : ClipOval(
              child: CachedNetworkImage(
                imageUrl: url,
                width: 40,
                height: 40,
                fit: BoxFit.cover,
                memCacheWidth: 1080,
                placeholder: (_, _) =>
                    const Center(child: CircularProgressIndicator()),
                errorWidget: (_, _, _) => const Icon(Icons.broken_image),
              ),
            ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  final DatingProfile profile;
  final VoidCallback onTapAvatar;
  const _ProfileCard({
    super.key,
    required this.profile,
    required this.onTapAvatar,
  });

  @override
  Widget build(BuildContext context) {
    final url = profile.primaryPhotoUrl;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(
              color: Colors.white.withValues(alpha: 0.05),
              child: url.isEmpty
                  ? const Icon(
                      Icons.person_outline,
                      color: Colors.white24,
                      size: 96,
                    )
                  : CachedNetworkImage(
                      imageUrl: url,
                      fit: BoxFit.cover,
                      memCacheWidth: 1080,
                      placeholder: (_, _) =>
                          const Center(child: CircularProgressIndicator()),
                      errorWidget: (_, _, _) => const Icon(Icons.broken_image),
                    ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.85),
                  ],
                  stops: const [0.5, 1],
                ),
              ),
            ),
            Positioned(
              left: 20,
              right: 20,
              bottom: 24,
              child: GestureDetector(
                onTap: onTapAvatar,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            profile.fullName.isNotEmpty
                                ? profile.fullName
                                : '@${profile.userName}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(
                          Icons.info_outline,
                          color: Colors.white70,
                          size: 18,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '@${profile.userName} · ${profile.galleryCount} foto',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SwipeButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  final VoidCallback onTap;
  const _SwipeButton({
    required this.icon,
    required this.color,
    required this.size,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          shape: BoxShape.circle,
          border: Border.all(color: color.withValues(alpha: 0.6), width: 2),
        ),
        child: Icon(icon, color: color, size: size * 0.5),
      ),
    );
  }
}

class _LoginRequiredView extends StatelessWidget {
  final String message;
  const _LoginRequiredView({required this.message});

  @override
  Widget build(BuildContext context) {
    return SizedBox.expand(
      child: Container(
        color: const Color(0xFF17121A),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lock_outline, color: Colors.white38, size: 48),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white54, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}
