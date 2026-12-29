import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../../core/widgets/card_shell.dart';
import '../../../models/feed_card/feed_card.dart';
import '../../collection/widgets/save_to_collection_button.dart';

class VideoCardView extends StatefulWidget {
  final VideoCard card;
  final bool isActive;

  const VideoCardView({super.key, required this.card, this.isActive = true});

  @override
  State<VideoCardView> createState() => _VideoCardViewState();
}

class _VideoCardViewState extends State<VideoCardView> {
  Player? _player;
  VideoController? _controller;

  bool get _hasSource => widget.card.videoUrl.isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (_hasSource) {
      final player = Player();
      _player = player;
      _controller = VideoController(player);
      player
        ..setPlaylistMode(PlaylistMode.single)
        ..open(Media(widget.card.videoUrl), play: widget.isActive);
      if (!widget.isActive) player.pause();
    }
  }

  @override
  void didUpdateWidget(covariant VideoCardView oldWidget) {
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
      child: CardShell(
        background: _hasSource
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
        bottomContent: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "@${widget.card.username}",
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 16,
              ),
            ),
            if (widget.card.description.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                widget.card.description,
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
            ],
          ],
        ),
        actions: [
          CardActionButton(
            icon: Icons.favorite,
            label: "${widget.card.likeCount}",
            onTap: () {},
          ),
          const CardActionButton(
            icon: Icons.share,
            label: "Paylaş",
            onTap: _noop,
          ),
          SaveToCollectionButton(card: widget.card),
        ],
      ),
    );
  }
}

void _noop() {}
