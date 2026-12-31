import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/media/video_player_dialog.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/product_card/youtube_feed_card.dart';
import '../../profile/application/social_providers.dart';
import 'nav_arrow_buttons.dart';
import 'channel_videos_dialog.dart';

class YoutubeFeedCardView extends ConsumerStatefulWidget {
  final YoutubeFeedCard card;

  const YoutubeFeedCardView({super.key, required this.card});

  @override
  ConsumerState<YoutubeFeedCardView> createState() =>
      _YoutubeFeedCardViewState();
}

class _YoutubeFeedCardViewState extends ConsumerState<YoutubeFeedCardView> {
  final ScrollController _scrollController = ScrollController();
  final List<LongVideoItem> _videos = [];
  final List<YoutubeChannel> _subscribedChannels = [];
  String? _cursor;
  bool _hasMore = true;
  bool _loading = false;
  bool _initialLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_maybeLoadMore);
    _loadInitial();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_maybeLoadMore);
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    setState(() {
      _initialLoading = true;
      _error = null;
    });
    await Future.wait([_loadSubscriptions(), _loadVideos(reset: true)]);
    if (mounted) setState(() => _initialLoading = false);
  }

  Future<void> _loadSubscriptions() async {
    try {
      final repo = ref.read(socialRepositoryProvider);
      final items = await repo.listMySubscriptions(limit: 30);
      if (!mounted) return;
      setState(() {
        _subscribedChannels
          ..clear()
          ..addAll(items.map((m) => YoutubeChannel.fromJson(m)));
      });
    } catch (_) {
      // Login değilse veya hata — üst şerit boş kalır
    }
  }

  Future<void> _loadVideos({bool reset = false}) async {
    if (_loading || (!reset && !_hasMore)) return;
    setState(() => _loading = true);
    try {
      final repo = ref.read(socialRepositoryProvider);
      final out = await repo.getVideoFeed(
        limit: 20,
        cursor: reset ? null : _cursor,
      );
      final items = (out['items'] as List?) ?? const [];
      final videos = items
          .whereType<Map>()
          .map((m) => LongVideoItem.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      if (!mounted) return;
      setState(() {
        if (reset) _videos.clear();
        _videos.addAll(videos);
        _cursor = out['next_cursor'] as String?;
        _hasMore = out['has_more'] == true;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _maybeLoadMore() {
    if (!_scrollController.hasClients) return;
    final threshold = _scrollController.position.maxScrollExtent - 800;
    if (_scrollController.position.pixels >= threshold) {
      _loadVideos();
    }
  }

  void _openChannel(YoutubeChannel channel) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ChannelVideosDialog(channel: channel),
    );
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
    if (_initialLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _videos.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 12),
            TextButton(
              onPressed: _loadInitial,
              child: const Text('Tekrar dene'),
            ),
          ],
        ),
      );
    }

    return SizedBox.expand(
      child: Container(
        color: const Color(0xFF0F0F0F),
        child: SafeArea(
          child: Stack(
            children: [
              Column(
                children: [
                  if (_subscribedChannels.isNotEmpty) ...[
                    _SubscribedChannelsRow(
                      channels: _subscribedChannels,
                      onTapChannel: _openChannel,
                    ),
                    const Divider(color: Colors.white12, height: 1),
                  ],
                  Expanded(
                    child: _videos.isEmpty
                        ? const Center(
                            child: Text(
                              "Henüz video yok",
                              style: TextStyle(color: Colors.white54),
                            ),
                          )
                        : ListView.builder(
                            controller: _scrollController,
                            padding: const EdgeInsets.only(bottom: 16, top: 8),
                            itemCount: _videos.length + (_loading ? 1 : 0),
                            itemBuilder: (context, i) {
                              if (i >= _videos.length) {
                                return const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: Center(
                                    child: CircularProgressIndicator(),
                                  ),
                                );
                              }
                              final video = _videos[i];
                              return _VideoCard(
                                video: video,
                                onTapChannel: () => _openChannel(video.channel),
                                onTapVideo: () => _openVideo(video), // 👈 yeni
                              );
                            },
                          ),
                  ),
                ],
              ),
              const NavArrowOverlay(),
            ],
          ),
        ),
      ),
    );
  }
}

class _SubscribedChannelsRow extends StatelessWidget {
  final List<YoutubeChannel> channels;
  final ValueChanged<YoutubeChannel> onTapChannel;
  const _SubscribedChannelsRow({
    required this.channels,
    required this.onTapChannel,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 86,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        scrollDirection: Axis.horizontal,
        itemCount: channels.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (_, i) {
          final channel = channels[i];
          return GestureDetector(
            onTap: () => onTapChannel(channel),
            child: SizedBox(
              width: 56,
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: Colors.white.withValues(alpha: 0.08),
                    child: channel.avatarUrl.isEmpty
                        ? Text(
                            channel.name.isNotEmpty
                                ? channel.name[0].toUpperCase()
                                : "?",
                            style: const TextStyle(color: Colors.white),
                          )
                        : ClipOval(
                            child: CachedNetworkImage(
                              imageUrl: channel.avatarUrl,
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                              memCacheWidth: 1080,
                              placeholder: (_, _) => const Center(
                                child: CircularProgressIndicator(),
                              ),
                              errorWidget: (_, _, _) =>
                                  const Icon(Icons.broken_image),
                            ),
                          ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    channel.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 10),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _VideoCard extends StatelessWidget {
  final LongVideoItem video;
  final VoidCallback onTapChannel;
  final VoidCallback onTapVideo;
  const _VideoCard({
    required this.video,
    required this.onTapChannel,
    required this.onTapVideo,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: onTapVideo,
            child: Stack(
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Container(
                    color: Colors.white.withValues(alpha: 0.05),
                    child: video.thumbnailUrl.isEmpty
                        ? const Icon(
                            Icons.play_circle_outline,
                            color: Colors.white24,
                            size: 48,
                          )
                        : CachedNetworkImage(
                            imageUrl: video.thumbnailUrl,
                            fit: BoxFit.cover,
                            memCacheWidth: 1080,
                            placeholder: (_, _) => const Center(
                              child: CircularProgressIndicator(),
                            ),
                            errorWidget: (_, _, _) =>
                                const Icon(Icons.broken_image),
                          ),
                  ),
                ),
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      formatClockDuration(video.duration),
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                  ),
                ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  onTap: onTapChannel,
                  child: CircleAvatar(
                    radius: 18,
                    backgroundColor: Colors.white.withValues(alpha: 0.08),
                    child: video.channel.avatarUrl.isEmpty
                        ? Text(
                            video.channel.name.isNotEmpty
                                ? video.channel.name[0].toUpperCase()
                                : "?",
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                          )
                        : ClipOval(
                            child: CachedNetworkImage(
                              imageUrl: video.channel.avatarUrl,
                              width: 36,
                              height: 36,
                              fit: BoxFit.cover,
                              memCacheWidth: 1080,
                              placeholder: (_, _) => const Center(
                                child: CircularProgressIndicator(),
                              ),
                              errorWidget: (_, _, _) =>
                                  const Icon(Icons.broken_image),
                            ),
                          ),
                  ),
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
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      GestureDetector(
                        onTap: onTapChannel,
                        child: Text(
                          video.channel.name,
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      Text(
                        "${formatCompactCount(video.viewCount)} görüntülenme · ${formatTimeAgo(video.uploadedAt)}",
                        style: const TextStyle(
                          color: Colors.white38,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                if (video.isSubscribed)
                  const Padding(
                    padding: EdgeInsets.only(left: 6),
                    child: Icon(
                      Icons.check_circle,
                      color: Colors.white38,
                      size: 16,
                    ),
                  ),
                const Icon(Icons.more_vert, color: Colors.white38, size: 18),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
