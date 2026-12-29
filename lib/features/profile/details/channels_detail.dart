import 'package:flutter/material.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/detail_kit.dart';
import '../../../../models/channel.dart';
import '../../../../models/feed_card/feed_card.dart';
import '../widgets/channels_profile_card_view.dart';

/// Kanallar modülünün masaüstü detay paneli görünümü: kanal özetleri.
/// Videolar lazy yüklenir (ChannelDetailSheet / ChannelVideosDialog) —
/// bu panel senkron build olduğu için sadece kanal bilgisini gösterir.
Widget buildChannelsDetail(BuildContext context, ChannelsProfileCard card) {
  const accent = ChannelsProfileCardView.moduleAccent;

  return DetailPage(
    title: 'Kanallar',
    subtitle:
        '${formatInt(card.totalSubscribers)} abone · ${card.channels.length} kanal',
    icon: Icons.ondemand_video_outlined,
    accent: accent,
    children: [
      DetailSection(
        title: 'Özet',
        spacing: 0,
        children: [
          DetailRow(
            label: 'Toplam abone',
            value: formatInt(card.totalSubscribers),
          ),
          DetailRow(label: 'Toplam video', value: formatInt(card.totalVideos)),
          DetailRow(label: 'Kanal', value: formatInt(card.channels.length)),
        ],
      ),
      DetailSection(
        title: 'Kanallarım (${card.channels.length})',
        children: [
          if (card.channels.isEmpty)
            const DetailEmpty('Henüz kanal oluşturulmadı'),
          for (final c in card.channels) _channelItem(c, accent),
        ],
      ),
    ],
  );
}

Widget _channelItem(Channel c, Color accent) {
  return DetailItem(
    accent: accent,
    icon: Icons.ondemand_video_outlined,
    title: c.name,
    subtitle: c.handle.isNotEmpty ? '@${c.handle}' : null,
    rows: [
      DetailRow(label: 'Abone', value: formatInt(c.subscriberCount)),
      DetailRow(label: 'Video', value: formatInt(c.videoCount)),
      DetailRow(
        label: 'Görünürlük',
        value: c.isPublic ? 'Herkese açık' : 'Özel',
      ),
      DetailRow(label: 'Oluşturulma', value: formatDate(c.createdDate)),
      if (c.description.isNotEmpty) DetailParagraph(c.description),
    ],
  );
}
