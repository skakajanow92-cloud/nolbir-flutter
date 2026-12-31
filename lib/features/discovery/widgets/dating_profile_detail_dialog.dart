import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../../models/product_card/dating_swipe_card.dart';

class DatingProfileDetailDialog extends StatelessWidget {
  final DatingProfile profile;

  const DatingProfileDetailDialog({super.key, required this.profile});

  static const accent = Color(0xFFFF5864);

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFF17121A),
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            children: [
              if (profile.photos.isNotEmpty)
                SizedBox(
                  height: 320,
                  child: PageView.builder(
                    itemCount: profile.photos.length,
                    itemBuilder: (_, i) {
                      final p = profile.photos[i];
                      final url = p.url ?? '';
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: url.isEmpty
                              ? Container(
                                  color: Colors.white.withValues(alpha: 0.05),
                                  child: const Icon(
                                    Icons.person_outline,
                                    color: Colors.white24,
                                    size: 64,
                                  ),
                                )
                              : CachedNetworkImage(
                                  imageUrl: url,
                                  fit: BoxFit.cover,
                                  memCacheWidth: 1080,
                                  placeholder: (_, _) => const Center(
                                    child: CircularProgressIndicator(),
                                  ),
                                  errorWidget: (_, _, _) =>
                                      const Icon(Icons.broken_image),
                                ),
                        ),
                      );
                    },
                  ),
                )
              else
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: AspectRatio(
                    aspectRatio: 1.1,
                    child: Container(
                      color: Colors.white.withValues(alpha: 0.05),
                      child: const Icon(
                        Icons.person_outline,
                        color: Colors.white24,
                        size: 64,
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              Text(
                profile.fullName.isNotEmpty
                    ? profile.fullName
                    : '@${profile.userName}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '@${profile.userName} · ${profile.galleryCount} foto',
                style: const TextStyle(color: Colors.white54, fontSize: 13),
              ),
            ],
          ),
        );
      },
    );
  }
}
