import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../models/feed_card/second_hand_profile_card.dart';
import '../../../models/second_hand.dart';
import 'second_hand_listing_dialogs.dart';

class SecondHandProfileCardView extends ConsumerWidget {
  final SecondHandProfileCard card;
  const SecondHandProfileCardView({super.key, required this.card});

  static const moduleAccent = Color(0xFF3A6B4A);
  static const _base = Color(0xFF0E1410);
  static const _baseEnd = Color(0xFF151C17);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final size = MediaQuery.of(context).size;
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    const Icon(
                      Icons.storefront_outlined,
                      color: moduleAccent,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      "İkinci El",
                      style: TextStyle(color: Colors.white54, fontSize: 14),
                    ),
                    const Spacer(),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: moduleAccent,
                        side: BorderSide(
                          color: moduleAccent.withValues(alpha: 0.5),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        minimumSize: const Size(0, 30),
                        textStyle: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      icon: const Icon(Icons.add, size: 14),
                      label: const Text("Yeni İlan"),
                      onPressed: () => openCreateListingDialog(context, ref),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  "İlanlarım (${card.listings.length})",
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: card.listings.isEmpty
                    ? const Center(
                        child: Text(
                          "Henüz ilan yok",
                          style: TextStyle(color: Colors.white38, fontSize: 13),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        itemCount: card.listings.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (_, i) => _ListingRow(
                          listing: card.listings[i],
                          onTap: () => openListingDetailDialog(
                            context,
                            ref,
                            card.listings[i].id,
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

class _ListingRow extends StatelessWidget {
  final SecondHandListing listing;
  final VoidCallback onTap;
  const _ListingRow({required this.listing, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: SecondHandProfileCardView.moduleAccent.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: SecondHandProfileCardView.moduleAccent.withValues(
              alpha: 0.3,
            ),
          ),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 72,
                height: 48,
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
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    "${listing.price} ${listing.currency}",
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: listing.listingStatus == 1
                    ? Colors.greenAccent.withValues(alpha: 0.2)
                    : Colors.orangeAccent.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                listing.statusLabel,
                style: TextStyle(
                  color: listing.listingStatus == 1
                      ? Colors.greenAccent
                      : Colors.orangeAccent,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
