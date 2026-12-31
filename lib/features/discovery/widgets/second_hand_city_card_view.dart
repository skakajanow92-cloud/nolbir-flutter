import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../models/feed_card/second_hand_city_card.dart';
import '../../../models/second_hand.dart';
import '../../profile/application/second_hand_providers.dart';
import '../../profile/widgets/second_hand_listing_dialogs.dart';

class SecondHandCityCardView extends ConsumerStatefulWidget {
  final SecondHandCityCard card;
  const SecondHandCityCardView({super.key, required this.card});

  static Color get accent => Color(0xFF3A6B4A);

  @override
  ConsumerState<SecondHandCityCardView> createState() =>
      _SecondHandCityCardViewState();
}

class _SecondHandCityCardViewState
    extends ConsumerState<SecondHandCityCardView> {
  static const accent = Color(0xFF3A6B4A);
  static const _base = Color(0xFF0E1410);

  final List<SecondHandListing> _listings = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final repo = ref.read(secondHandRepositoryProvider);
      final out = await repo.listListings(city: widget.card.city, limit: 20);
      final items = (out['items'] as List?) ?? const [];
      final listings = items
          .whereType<Map>()
          .map((m) => SecondHandListing.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      if (!mounted) return;
      setState(() {
        _listings
          ..clear()
          ..addAll(listings);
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

  @override
  Widget build(BuildContext context) {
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
                      Icons.location_city_outlined,
                      color: accent,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      "${widget.card.city} İlanları",
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                    ? Center(
                        child: Text(
                          _error!,
                          style: const TextStyle(
                            color: Colors.redAccent,
                            fontSize: 12,
                          ),
                        ),
                      )
                    : _listings.isEmpty
                    ? const Center(
                        child: Text(
                          "Bu şehirde ilan yok",
                          style: TextStyle(color: Colors.white54),
                        ),
                      )
                    : GridView.builder(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: 10,
                              mainAxisSpacing: 10,
                              childAspectRatio: 0.78,
                            ),
                        itemCount: _listings.length,
                        itemBuilder: (context, i) => _CityListingCard(
                          listing: _listings[i],
                          onTap: () => openListingDetailDialog(
                            context,
                            ref,
                            _listings[i].id,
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

class _CityListingCard extends StatelessWidget {
  final SecondHandListing listing;
  final VoidCallback onTap;
  const _CityListingCard({required this.listing, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: SecondHandCityCardView.accent.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: SecondHandCityCardView.accent.withValues(alpha: 0.3),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(13),
                ),
                child: SizedBox(
                  width: double.infinity,
                  child:
                      listing.coverUrl != null && listing.coverUrl!.isNotEmpty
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
                            size: 32,
                          ),
                        ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    listing.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    "${listing.price} ${listing.currency}",
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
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
