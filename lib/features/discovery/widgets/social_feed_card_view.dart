import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../data/repositories/media_feed_repository.dart';
import '../../../core/widgets/vertical_card_feed.dart';
import '../../../models/product_card/social_feed_card.dart';
import '../../auth/application/auth_providers.dart';
import '../application/media_feed_providers.dart';
import 'nav_arrow_buttons.dart';

class SocialFeedCardView extends ConsumerStatefulWidget {
  final SocialFeedCard card;
  const SocialFeedCardView({super.key, required this.card});

  @override
  ConsumerState<SocialFeedCardView> createState() => _SocialFeedCardViewState();
}

class _SocialFeedCardViewState extends ConsumerState<SocialFeedCardView> {
  static const accent = Color(0xFFE1306C);
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_maybeLoadMore);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_maybeLoadMore);
    _scrollController.dispose();
    super.dispose();
  }

  void _maybeLoadMore() {
    if (!_scrollController.hasClients) return;
    final threshold = _scrollController.position.maxScrollExtent - 600;
    if (_scrollController.position.pixels >= threshold) {
      ref.read(postFeedProvider.notifier).loadMore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final postsAsync = ref.watch(postFeedProvider);
    final storiesAsync = ref.watch(storyFeedProvider);
    final feedController = VerticalFeedController.maybeOf(context);

    return SizedBox.expand(
      child: Container(
        color: const Color(0xFF0B0B0B),
        child: SafeArea(
          child: Stack(
            children: [
              Column(
                children: [
                  _StoriesRow(stories: storiesAsync.value ?? const []),
                  const Divider(color: Colors.white12, height: 1),
                  Expanded(
                    child: postsAsync.when(
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (e, _) => Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            "Postlar yüklenemedi: $e",
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.redAccent,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                      data: (posts) {
                        if (posts.isEmpty) {
                          return const Center(
                            child: Text(
                              "Henüz post yok",
                              style: TextStyle(color: Colors.white54),
                            ),
                          );
                        }
                        return ListView.builder(
                          controller: _scrollController,
                          itemCount: posts.length,
                          itemBuilder: (context, i) => _PostTile(
                            post: posts[i],
                            onToggleLike: () => _toggleLike(posts[i]),
                            onOpenComments: () => _openComments(posts[i]),
                            onView: () => _recordView(posts[i]),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
              if (feedController != null) const NavArrowOverlay(),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _toggleLike(SocialPost post) async {
    if (!ref.read(isUserProvider)) {
      _showLoginSnackBar();
      return;
    }
    final repo = ref.read(mediaFeedRepositoryProvider);
    try {
      if (post.likedByMe) {
        await repo.unlikePost(post.id);
      } else {
        await repo.likePost(post.id);
      }
      // Post listesini yenile — likedByMe/likeCount güncellenir
      ref.invalidate(postFeedProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("Beğeni başarısız: $e")));
      }
    }
  }

  Future<void> _openComments(SocialPost post) async {
    if (!ref.read(isUserProvider)) {
      _showLoginSnackBar();
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF151515),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _CommentsSheet(postId: post.id),
    );
    ref.invalidate(postFeedProvider);
  }

  Future<void> _recordView(SocialPost post) async {
    try {
      await ref.read(mediaFeedRepositoryProvider).recordPostView(post.id);
    } catch (_) {
      // Görüntüleme kaydı başarısız olsa da UI akışı bozulmasın
    }
  }

  void _showLoginSnackBar() {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text("Bu işlem için giriş yapın.")));
  }
}

class _StoriesRow extends StatelessWidget {
  final List<StoryItem> stories;
  const _StoriesRow({required this.stories});

  @override
  Widget build(BuildContext context) {
    if (stories.isEmpty) return const SizedBox(height: 8);
    return SizedBox(
      height: 96,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        scrollDirection: Axis.horizontal,
        itemCount: stories.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, i) => _StoryBubble(story: stories[i]),
      ),
    );
  }
}

class _StoryBubble extends StatelessWidget {
  final StoryItem story;
  const _StoryBubble({required this.story});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 60,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: story.isViewed
                  ? null
                  : const LinearGradient(
                      colors: [
                        Color(0xFFFEDA75),
                        Color(0xFFE1306C),
                        Color(0xFF833AB4),
                      ],
                    ),
              border: story.isViewed
                  ? Border.all(color: Colors.white24, width: 2)
                  : null,
            ),
            child: CircleAvatar(
              radius: 25,
              backgroundColor: Colors.white.withValues(alpha: 0.08),
              child: story.avatarUrl.isEmpty
                  ? Text(
                      story.username.isNotEmpty
                          ? story.username[0].toUpperCase()
                          : "?",
                      style: const TextStyle(color: Colors.white),
                    )
                  : ClipOval(
                      child: CachedNetworkImage(
                        imageUrl: story.avatarUrl,
                        width: 50,
                        height: 50,
                        fit: BoxFit.cover,
                        memCacheWidth: 1080,
                        placeholder: (_, _) =>
                            const Center(child: CircularProgressIndicator()),
                        errorWidget: (_, _, _) =>
                            const Icon(Icons.broken_image),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            story.username,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _PostTile extends StatelessWidget {
  final SocialPost post;
  final VoidCallback onToggleLike;
  final VoidCallback onOpenComments;
  final VoidCallback onView;

  const _PostTile({
    required this.post,
    required this.onToggleLike,
    required this.onOpenComments,
    required this.onView,
  });

  @override
  Widget build(BuildContext context) {
    // Görüntüleme kaydı — widget ilk kez build edildiğinde
    WidgetsBinding.instance.addPostFrameCallback((_) => onView());

    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: Colors.white.withValues(alpha: 0.08),
                  child: post.avatarUrl.isEmpty
                      ? Text(
                          post.username.isNotEmpty
                              ? post.username[0].toUpperCase()
                              : "?",
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                          ),
                        )
                      : ClipOval(
                          child: CachedNetworkImage(
                            imageUrl: post.avatarUrl,
                            width: 32,
                            height: 32,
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
                const SizedBox(width: 10),
                Text(
                  post.username,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                const Icon(Icons.more_horiz, color: Colors.white38, size: 18),
              ],
            ),
          ),
          AspectRatio(aspectRatio: 1, child: _PostMedia(post: post)),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
            child: Row(
              children: [
                IconButton(
                  icon: Icon(
                    post.likedByMe ? Icons.favorite : Icons.favorite_border,
                    color: post.likedByMe
                        ? _SocialFeedCardViewState.accent
                        : Colors.white70,
                  ),
                  onPressed: onToggleLike,
                ),
                IconButton(
                  icon: const Icon(
                    Icons.chat_bubble_outline,
                    color: Colors.white70,
                    size: 22,
                  ),
                  onPressed: onOpenComments,
                ),
                const SizedBox(width: 4),
                const Icon(
                  Icons.send_outlined,
                  color: Colors.white70,
                  size: 22,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Text(
              "${post.likeCount} beğenme",
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (post.caption.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
              child: RichText(
                text: TextSpan(
                  children: [
                    TextSpan(
                      text: "${post.username} ",
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    TextSpan(
                      text: post.caption,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (post.commentCount > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
              child: GestureDetector(
                onTap: onOpenComments,
                child: Text(
                  "${post.commentCount} yorumun tümünü gör",
                  style: const TextStyle(color: Colors.white38, fontSize: 12),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PostMedia extends StatelessWidget {
  final SocialPost post;
  const _PostMedia({required this.post});

  @override
  Widget build(BuildContext context) {
    final urls = post.mediaUrls.isNotEmpty
        ? post.mediaUrls
        : (post.imageUrl.isNotEmpty ? [post.imageUrl] : <String>[]);
    if (urls.isEmpty) {
      return Container(
        color: Colors.white.withValues(alpha: 0.05),
        child: const Icon(
          Icons.image_outlined,
          color: Colors.white24,
          size: 48,
        ),
      );
    }
    if (urls.length == 1) {
      return CachedNetworkImage(
        imageUrl: urls[0],
        fit: BoxFit.cover,
        memCacheWidth: 1080,
        placeholder: (_, _) => const Center(child: CircularProgressIndicator()),
        errorWidget: (_, _, _) => const Icon(Icons.broken_image),
      );
    }
    return PageView.builder(
      itemCount: urls.length,
      itemBuilder: (_, i) => CachedNetworkImage(
        imageUrl: urls[i],
        fit: BoxFit.cover,
        memCacheWidth: 1080,
        placeholder: (_, _) =>
            const Center(child: CircularProgressIndicator()),
        errorWidget: (_, _, _) => const Icon(Icons.broken_image),
      ),
    );
  }
}

class _CommentsSheet extends ConsumerStatefulWidget {
  final String postId;
  const _CommentsSheet({required this.postId});

  @override
  ConsumerState<_CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends ConsumerState<_CommentsSheet> {
  final _controller = TextEditingController();
  bool _submitting = false;
  List<PostComment>? _comments;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final repo = ref.read(mediaFeedRepositoryProvider);
      final comments = await repo.fetchComments(postId: widget.postId);
      if (mounted) setState(() => _comments = comments);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _submit() async {
    if (!ref.read(isUserProvider)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Yorum yapmak için giriş yapın.")),
      );
      return;
    }
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    setState(() => _submitting = true);
    try {
      await ref
          .read(mediaFeedRepositoryProvider)
          .addComment(postId: widget.postId, text: text);
      _controller.clear();
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.6,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                "Yorumlar",
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const Divider(color: Colors.white12, height: 1),
            Expanded(
              child: _comments == null
                  ? const Center(child: CircularProgressIndicator())
                  : _comments!.isEmpty
                  ? const Center(
                      child: Text(
                        "Henüz yorum yok",
                        style: TextStyle(color: Colors.white54),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: _comments!.length,
                      itemBuilder: (_, i) {
                        final c = _comments![i];
                        return ListTile(
                          leading: CircleAvatar(
                            backgroundColor: Colors.white10,
                            child: Text(
                              c.userName.isNotEmpty
                                  ? c.userName[0].toUpperCase()
                                  : '?',
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                          title: Text(
                            '@${c.userName}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                          ),
                          subtitle: Text(
                            c.text,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  _error!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        hintText: "Yorum yaz...",
                        hintStyle: TextStyle(color: Colors.white38),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.send, color: Colors.white),
                    onPressed: _submitting ? null : _submit,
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
