import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../../models/product_card/video_feed_card.dart';
import '../../auth/application/auth_providers.dart';
import '../application/media_feed_providers.dart';
import 'nav_arrow_buttons.dart';

class VideoFeedCardView extends ConsumerStatefulWidget {
  final VideoFeedCard card;
  final bool isActive;

  const VideoFeedCardView({
    super.key,
    required this.card,
    this.isActive = true,
  });

  @override
  ConsumerState<VideoFeedCardView> createState() => _VideoFeedCardViewState();
}

class _VideoFeedCardViewState extends ConsumerState<VideoFeedCardView> {
  late final PageController _innerController;
  int _innerIndex = 0;

  @override
  void initState() {
    super.initState();
    _innerController = PageController();
  }

  @override
  void dispose() {
    _innerController.dispose();
    super.dispose();
  }

  void _onInnerPageChanged(int index) {
    setState(() => _innerIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    final reelsAsync = ref.watch(reelFeedProvider);

    return reelsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(
        child: Text(
          "Reels yüklenemedi: $e",
          style: const TextStyle(color: Colors.redAccent, fontSize: 12),
        ),
      ),
      data: (videos) {
        if (videos.isEmpty) {
          return const Center(
            child: Text(
              "Henüz reel yok",
              style: TextStyle(color: Colors.white54),
            ),
          );
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              controller: _innerController,
              scrollDirection: Axis.vertical,
              itemCount: videos.length,
              onPageChanged: _onInnerPageChanged,
              itemBuilder: (context, i) => _FeedVideoPage(
                item: videos[i],
                isActive: widget.isActive && i == _innerIndex,
                onToggleLike: () => _toggleLike(videos[i]),
              ),
            ),
            const NavArrowOverlay(),
          ],
        );
      },
    );
  }

  Future<void> _toggleLike(FeedVideoItem item) async {
    if (!ref.read(isUserProvider)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Beğenmek için giriş yapın.")),
      );
      return;
    }
    final repo = ref.read(mediaFeedRepositoryProvider);
    try {
      if (item.likedByMe) {
        await repo.unlikePost(item.id);
      } else {
        await repo.likePost(item.id);
      }
      ref.invalidate(reelFeedProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("Beğeni başarısız: $e")));
      }
    }
  }
}

class _FeedVideoPage extends StatefulWidget {
  final FeedVideoItem item;
  final bool isActive;
  final VoidCallback onToggleLike;

  const _FeedVideoPage({
    required this.item,
    required this.isActive,
    required this.onToggleLike,
  });

  @override
  State<_FeedVideoPage> createState() => _FeedVideoPageState();
}

class _FeedVideoPageState extends State<_FeedVideoPage> {
  Player? _player;
  VideoController? _controller;

  bool get _hasSource => widget.item.videoUrl.isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (_hasSource) {
      final player = Player();
      _player = player;
      _controller = VideoController(player);
      player
        ..setPlaylistMode(PlaylistMode.single)
        ..open(Media(widget.item.videoUrl), play: widget.isActive);
      if (!widget.isActive) player.pause();
    }
  }

  @override
  void didUpdateWidget(covariant _FeedVideoPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final player = _player;
    if (player != null && widget.isActive != oldWidget.isActive) {
      widget.isActive ? player.play() : player.pause();
    }
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  void _togglePlayPause() {
    final player = _player;
    if (player == null) return;
    player.state.playing ? player.pause() : player.play();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _togglePlayPause,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _hasSource
              ? Video(
                  controller: _controller!,
                  fit: BoxFit.cover,
                  controls: NoVideoControls,
                )
              : Container(
                  color: Colors.black,
                  alignment: Alignment.center,
                  child: const Icon(
                    Icons.videocam_off,
                    color: Colors.white24,
                    size: 64,
                  ),
                ),
          Positioned(
            left: 16,
            right: 90,
            bottom: 32,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "@${widget.item.username}",
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  widget.item.description,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                ),
              ],
            ),
          ),
          Positioned(
            right: 12,
            bottom: 60,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  onTap: widget.onToggleLike,
                  child: _ActionIcon(
                    icon: widget.item.likedByMe
                        ? Icons.favorite
                        : Icons.favorite_border,
                    label: "${widget.item.likeCount}",
                  ),
                ),
                const SizedBox(height: 18),
                _ActionIcon(
                  icon: Icons.comment,
                  label: "${widget.item.commentCount}",
                ),
                const SizedBox(height: 18),
                const _ActionIcon(icon: Icons.share, label: "Paylaş"),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionIcon extends StatelessWidget {
  final IconData icon;
  final String label;
  const _ActionIcon({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Icon(icon, color: Colors.white, size: 28),
        const SizedBox(height: 2),
        Text(label, style: const TextStyle(color: Colors.white, fontSize: 11)),
      ],
    );
  }
}
