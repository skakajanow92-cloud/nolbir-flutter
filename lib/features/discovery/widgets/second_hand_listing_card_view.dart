import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/widgets/dm_chat_dialog.dart';
import '../../../models/feed_card/second_hand_listing_card.dart';
import '../../profile/widgets/second_hand_listing_dialogs.dart';

class SecondHandListingCardView extends ConsumerWidget {
  final SecondHandListingCard card;
  const SecondHandListingCardView({super.key, required this.card});

  static const accent = Color(0xFF3A6B4A);
  static const _base = Color(0xFF0E1410);
  static const _baseEnd = Color(0xFF151C17);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listing = card.listing;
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
                      "İkinci El",
                      style: TextStyle(color: Colors.white54, fontSize: 14),
                    ),
                    const Spacer(),
                    if (listing.locationCity != null &&
                        listing.locationCity!.isNotEmpty)
                      Row(
                        children: [
                          const Icon(
                            Icons.location_on_outlined,
                            color: Colors.white54,
                            size: 14,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            listing.locationCity!,
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Container(
                          color: Colors.white.withValues(alpha: 0.05),
                          child:
                              listing.coverUrl != null &&
                                  listing.coverUrl!.isNotEmpty
                              ? CachedNetworkImage(
                                  imageUrl: listing.coverUrl!,
                                  fit: BoxFit.cover,
                                  memCacheWidth: 1080,
                                  placeholder: (_, _) => const Center(
                                    child: CircularProgressIndicator(),
                                  ),
                                  errorWidget: (_, _, _) =>
                                      const Icon(Icons.broken_image),
                                )
                              : const Icon(
                                  Icons.image_outlined,
                                  color: Colors.white24,
                                  size: 96,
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
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                listing.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                "${listing.price} ${listing.currency}",
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: FilledButton.icon(
                                      icon: const Icon(
                                        Icons.open_in_new,
                                        size: 16,
                                      ),
                                      label: const Text("İlanı Görüntüle"),
                                      onPressed: () => openListingDetailDialog(
                                        context,
                                        ref,
                                        listing.id,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: accent,
                                    ),
                                    icon: const Icon(
                                      Icons.handshake_outlined,
                                      size: 16,
                                    ),
                                    label: const Text("Pazarlık"),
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
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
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
