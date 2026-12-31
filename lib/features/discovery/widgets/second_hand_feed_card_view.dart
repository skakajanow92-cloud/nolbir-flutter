import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nolbir/models/feed_card/second_hand_feed_card.dart';
import '../../../core/widgets/dm_chat_dialog.dart';
import '../../../models/second_hand.dart';
import '../../profile/application/second_hand_providers.dart';
import '../../profile/widgets/second_hand_listing_dialogs.dart';

class SecondHandFeedCardView extends ConsumerStatefulWidget {
  const SecondHandFeedCardView({super.key, required SecondHandFeedCard card});

  static Color get accent => Color(0xFF3A6B4A);

  @override
  ConsumerState<SecondHandFeedCardView> createState() =>
      _SecondHandFeedCardViewState();
}

class _SecondHandFeedCardViewState
    extends ConsumerState<SecondHandFeedCardView> {
  static const accent = Color(0xFF3A6B4A);
  static const _base = Color(0xFF0E1410);

  final ScrollController _scrollController = ScrollController();
  final List<SecondHandListing> _listings = [];
  String? _cursor;
  bool _hasMore = true;
  bool _loading = false;
  bool _initialLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_maybeLoadMore);
    _load(reset: true);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_maybeLoadMore);
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading || (!reset && !_hasMore)) return;
    setState(() => _loading = true);
    try {
      final repo = ref.read(secondHandRepositoryProvider);
      final out = await repo.listListings(
        limit: 20,
        cursor: reset ? null : _cursor,
      );
      final items = (out['items'] as List?) ?? const [];
      final listings = items
          .whereType<Map>()
          .map((m) => SecondHandListing.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      if (!mounted) return;
      setState(() {
        if (reset) _listings.clear();
        _listings.addAll(listings);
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

  void _maybeLoadMore() {
    if (!_scrollController.hasClients) return;
    final threshold = _scrollController.position.maxScrollExtent - 800;
    if (_scrollController.position.pixels >= threshold) {
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_initialLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _listings.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => _load(reset: true),
              child: const Text('Tekrar dene'),
            ),
          ],
        ),
      );
    }

    return SizedBox.expand(
      child: Container(
        color: _base,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                child: Row(
                  children: [
                    const Icon(
                      Icons.storefront_outlined,
                      color: accent,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      "İkinci El İlanlar",
                      style: TextStyle(color: Colors.white54, fontSize: 14),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _listings.isEmpty
                    ? const Center(
                        child: Text(
                          "Henüz ilan yok",
                          style: TextStyle(color: Colors.white54),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: () => _load(reset: true),
                        child: ListView.separated(
                          controller: _scrollController,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          itemCount: _listings.length + (_loading ? 1 : 0),
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (context, i) {
                            if (i >= _listings.length) {
                              return const Padding(
                                padding: EdgeInsets.all(16),
                                child: Center(
                                  child: CircularProgressIndicator(),
                                ),
                              );
                            }
                            final listing = _listings[i];
                            return _ListingTile(
                              listing: listing,
                              onTap: () => openListingDetailDialog(
                                context,
                                ref,
                                listing.id,
                              ),
                            );
                          },
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ListingTile extends StatelessWidget {
  final SecondHandListing listing;
  final VoidCallback onTap;
  const _ListingTile({required this.listing, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: SecondHandFeedCardView.accent.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: SecondHandFeedCardView.accent.withValues(alpha: 0.3),
          ),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 90,
                height: 60,
                child: listing.coverUrl != null && listing.coverUrl!.isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: listing.coverUrl!,
                        fit: BoxFit.cover,
                        memCacheWidth: 1080,
                        placeholder: (_, _) =>
                            const Center(child: CircularProgressIndicator()),
                        errorWidget: (_, _, _) =>
                            const Icon(Icons.broken_image),
                      )
                    : Container(
                        color: Colors.white10,
                        child: const Icon(
                          Icons.image_outlined,
                          color: Colors.white24,
                          size: 20,
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    listing.title,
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
                    "${listing.price} ${listing.currency}",
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (listing.locationCity != null &&
                      listing.locationCity!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        listing.locationCity!,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  SizedBox(height: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(
                          Icons.handshake_outlined,
                          color: Colors.white70,
                          size: 20,
                        ),
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => DmChatDialog(
                            threadType: 1,
                            relatedListingId: listing.id,
                            recipientUserId: listing.sellerUserId,
                            recipientName: "Satıcı",
                          ),
                        ),
                      ),
                      const Icon(
                        Icons.chevron_right,
                        color: Colors.white38,
                        size: 18,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: Colors.white38, size: 18),
          ],
        ),
      ),
    );
  }
}
