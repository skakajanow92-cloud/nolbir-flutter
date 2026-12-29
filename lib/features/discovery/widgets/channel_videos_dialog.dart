import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/media/video_player_dialog.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/product_card/youtube_feed_card.dart';
import '../../profile/application/social_providers.dart';

class ChannelVideosDialog extends ConsumerStatefulWidget {
  final YoutubeChannel channel;

  const ChannelVideosDialog({super.key, required this.channel});

  @override
  ConsumerState<ChannelVideosDialog> createState() =>
      _ChannelVideosDialogState();
}

class _ChannelVideosDialogState extends ConsumerState<ChannelVideosDialog> {
  final List<LongVideoItem> _videos = [];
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
      final out = await repo.listChannelVideos(
        widget.channel.id,
        limit: 20,
        cursor: _cursor,
      );
      final items = (out['items'] as List?) ?? const [];
      final videos = items
          .whereType<Map>()
          .map((m) => LongVideoItem.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      if (!mounted) return;
      setState(() {
        _videos.addAll(videos);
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

  void _openVideo(LongVideoItem video) {
    if (video.videoUrl.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Video henüz işlenmedi')));
      return;
    }
    showDialog<void>(
      context: context,
      builder: (_) =>
          VideoPlayerDialog(videoUrl: video.videoUrl, title: video.title),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFF0F0F0F),
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: Colors.white.withValues(alpha: 0.08),
                    child: widget.channel.avatarUrl.isEmpty
                        ? Text(
                            widget.channel.name.isNotEmpty
                                ? widget.channel.name[0].toUpperCase()
                                : "?",
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                            ),
                          )
                        : ClipOval(
                            child: Image.network(
                              widget.channel.avatarUrl,
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                            ),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.channel.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          "${formatCompactCount(widget.channel.subscriberCount)} abone",
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(color: Colors.white12, height: 1),
              const SizedBox(height: 8),
              if (_initialLoading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'Videolar alınamadı: $_error',
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 12,
                    ),
                  ),
                )
              else if (_videos.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Henüz video paylaşılmadı',
                    style: TextStyle(color: Colors.white38, fontSize: 13),
                  ),
                )
              else
                for (final video in _videos)
                  _ChannelVideoRow(
                    video: video,
                    onTap: () => _openVideo(video),
                  ),
            ],
          ),
        );
      },
    );
  }
}

class _ChannelVideoRow extends StatelessWidget {
  final LongVideoItem video;
  final VoidCallback onTap;
  const _ChannelVideoRow({required this.video, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 140,
                    height: 79,
                    child: video.thumbnailUrl.isEmpty
                        ? Container(
                            color: Colors.white.withValues(alpha: 0.06),
                            child: const Icon(
                              Icons.play_circle_outline,
                              color: Colors.white24,
                            ),
                          )
                        : Image.network(video.thumbnailUrl, fit: BoxFit.cover),
                  ),
                ),
                Positioned(
                  right: 4,
                  bottom: 4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      formatClockDuration(video.duration),
                      style: const TextStyle(color: Colors.white, fontSize: 10),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    "${formatCompactCount(video.viewCount)} görüntülenme · ${formatTimeAgo(video.uploadedAt)}",
                    style: const TextStyle(color: Colors.white54, fontSize: 11),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
