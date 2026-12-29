import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/media/video_player_dialog.dart';
import '../../../models/feed_card/feed_card.dart';
import '../../../models/channel.dart';
import '../../../core/utils/formatters.dart';
import '../../../models/product_card/youtube_feed_card.dart';
import '../application/profile_providers.dart';
import '../application/social_providers.dart';

/// Kanallar Profili — onuncu profil modülü.
///
/// TASARIM NOTU: Bu modül Wallet'taki "birden fazla hesap" desenini
/// izliyor — kullanıcı birden fazla kanala sahip olabilir, her kanalın
/// kendi abone/izlenme/video/yorum verisi var. Kanal yönetimi (video
/// listesi + yorum moderasyonu) Insurance modülündeki
/// `PolicyDetailSheet` presedanıyla aynı mantıkla bir detay sheet'te
/// yapılıyor — mini karta dokununca açılıyor.
///
/// Modül vurgu rengi: kızıl-turuncu — Tanışma modülünün pembe-gülünden
/// (0xFFB23A56) bilerek farklı ton ailesi, "yayın/içerik" hissi.
class ChannelsProfileCardView extends StatelessWidget {
  final ChannelsProfileCard card;

  const ChannelsProfileCardView({super.key, required this.card});

  static const moduleAccent = Color(0xFFB8451F);
  static const _base = Color(0xFF150F0C);
  static const _baseEnd = Color(0xFF1E1612);

  @override
  Widget build(BuildContext context) {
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
                child: _Header(card: card),
              ),
              const SizedBox(height: 20),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: _StatsGrid(card: card),
              ),
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        "Kanallarım (${card.channels.length})",
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: moduleAccent,
                        side: BorderSide(
                          color: moduleAccent.withValues(alpha: 0.5),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        minimumSize: const Size(0, 34),
                        textStyle: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text("Yeni Kanal"),
                      onPressed: () => _openCreateChannelDialog(context),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: card.channels.isEmpty
                    ? const _EmptyHint(text: "Henüz kanal oluşturulmadı")
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        scrollDirection: Axis.horizontal,
                        itemCount: card.channels.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (context, i) =>
                            _ChannelMiniCard(channel: card.channels[i]),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final ChannelsProfileCard card;
  const _Header({required this.card});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(
              Icons.subscriptions_outlined,
              color: ChannelsProfileCardView.moduleAccent,
              size: 20,
            ),
            SizedBox(width: 8),
            Text(
              "Kanallar",
              style: TextStyle(color: Colors.white54, fontSize: 14),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          "${card.channels.length} kanal",
          style: const TextStyle(
            color: Colors.white,
            fontSize: 30,
            fontWeight: FontWeight.w700,
            height: 1.1,
          ),
        ),
      ],
    );
  }
}

class _StatsGrid extends StatelessWidget {
  final ChannelsProfileCard card;
  const _StatsGrid({required this.card});

  @override
  Widget build(BuildContext context) {
    final stats = <(String, String)>[
      ("Abone", formatCompactCount(card.totalSubscribers)),
      ("Video", "${card.totalVideos}"),
      ("Kanal", "${card.channels.length}"),
    ];

    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: stats.map((s) => _StatChip(label: s.$1, value: s.$2)).toList(),
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final String value;
  const _StatChip({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 96,
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        color: ChannelsProfileCardView.moduleAccent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: ChannelsProfileCardView.moduleAccent.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  final String text;
  const _EmptyHint({required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Align(
        alignment: Alignment.topLeft,
        child: Text(
          text,
          style: const TextStyle(color: Colors.white38, fontSize: 13),
        ),
      ),
    );
  }
}

class _ChannelMiniCard extends StatelessWidget {
  final Channel channel;
  const _ChannelMiniCard({required this.channel});

  @override
  Widget build(BuildContext context) {
    final color = _channelColor(channel.name);

    return GestureDetector(
      onTap: () => _openDetail(context),
      child: Container(
        width: 210,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: color.withValues(alpha: 0.4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: color,
                  child: Text(
                    channel.name.isNotEmpty
                        ? channel.name[0].toUpperCase()
                        : "?",
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    channel.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                ),
              ],
            ),
            const Spacer(),
            Text(
              "${formatCompactCount(channel.subscriberCount)} abone",
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              "${channel.videoCount} video",
              style: const TextStyle(color: Colors.white38, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }

  void _openDetail(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E1612),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => ChannelDetailSheet(channel: channel),
    );
  }
}

/// Kanal mini kartına dokununca açılan tam detay — video listesi ve
/// yorum moderasyonu (bkz. InsuranceProfileCardView'daki
/// PolicyDetailSheet presedanı).
class ChannelDetailSheet extends ConsumerStatefulWidget {
  final Channel channel;
  const ChannelDetailSheet({super.key, required this.channel});

  @override
  ConsumerState<ChannelDetailSheet> createState() => _ChannelDetailSheetState();
}

class _ChannelDetailSheetState extends ConsumerState<ChannelDetailSheet> {
  final List<ChannelVideo> _videos = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final repo = ref.read(socialRepositoryProvider);
      final out = await repo.listChannelVideos(widget.channel.id, limit: 50);
      final items = (out['items'] as List?) ?? const [];
      final videos = items
          .whereType<Map>()
          .map((m) => ChannelVideo.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      if (!mounted) return;
      setState(() {
        _videos.addAll(videos);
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

  void _openVideo(ChannelVideo video) {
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
    final channel = widget.channel;

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        return SafeArea(
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      channel.name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white54),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              if (channel.description.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  channel.description,
                  style: const TextStyle(color: Colors.white70, fontSize: 14),
                ),
              ],
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      "Videolar (${channel.videoCount})",
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: ChannelsProfileCardView.moduleAccent,
                      side: BorderSide(
                        color: ChannelsProfileCardView.moduleAccent.withValues(
                          alpha: 0.5,
                        ),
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
                    icon: const Icon(Icons.playlist_play, size: 14),
                    label: const Text("Oynatma Listesi"),
                    onPressed: () => _openPlaylistsDialog(context),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: ChannelsProfileCardView.moduleAccent,
                      side: BorderSide(
                        color: ChannelsProfileCardView.moduleAccent.withValues(
                          alpha: 0.5,
                        ),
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
                    icon: const Icon(Icons.upload_file_outlined, size: 14),
                    label: const Text("Video Yükle"),
                    onPressed: () => _openUploadDialog(context),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (_loading)
                const Center(child: CircularProgressIndicator())
              else if (_error != null)
                Text(
                  'Videolar alınamadı: $_error',
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                )
              else if (_videos.isEmpty)
                const Text(
                  "Henüz video paylaşılmadı",
                  style: TextStyle(color: Colors.white38, fontSize: 13),
                )
              else
                ..._videos.map(
                  (v) => _VideoRow(video: v, onTap: () => _openVideo(v)),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _openUploadDialog(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => _UploadVideoDialog(channel: widget.channel),
    );
  }

  Future<void> _openPlaylistsDialog(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => _PlaylistsDialog(channel: widget.channel),
    );
  }
}

class _VideoRow extends StatelessWidget {
  final ChannelVideo video;
  final VoidCallback onTap;
  const _VideoRow({required this.video, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Container(
              width: 72,
              height: 44,
              decoration: BoxDecoration(
                color: Colors.white10,
                borderRadius: BorderRadius.circular(8),
              ),
              alignment: Alignment.center,
              child: const Icon(Icons.play_arrow, color: Colors.white38),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    "${formatCompactCount(video.viewCount)} izlenme · "
                    "${video.commentCount} yorum · ${formatClockDuration(video.duration)}",
                    style: const TextStyle(color: Colors.white38, fontSize: 11),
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

// Kanal başına sabit, elle seçilmiş uyumlu bir palet (bkz. diğer
// modüllerdeki aynı yaklaşım).
const _channelPalette = <Color>[
  Color(0xFF5A2E1F),
  Color(0xFF5A4E1F),
  Color(0xFF3E4A5A),
  Color(0xFF4A3E5A),
];

Color _channelColor(String name) {
  final index = name.hashCode.abs() % _channelPalette.length;
  return _channelPalette[index];
}

Future<void> _openCreateChannelDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => const _CreateChannelDialog(),
  );
}

class _CreateChannelDialog extends ConsumerStatefulWidget {
  const _CreateChannelDialog();

  @override
  ConsumerState<_CreateChannelDialog> createState() =>
      _CreateChannelDialogState();
}

class _CreateChannelDialogState extends ConsumerState<_CreateChannelDialog> {
  final _nameController = TextEditingController();
  final _handleController = TextEditingController();
  final _descController = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _nameController.dispose();
    _handleController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameController.text.trim();
    final handle = _handleController.text.trim();
    if (name.isEmpty || handle.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Kanal adı ve handle zorunlu')),
      );
      return;
    }
    setState(() => _submitting = true);
    try {
      final repo = ref.read(socialRepositoryProvider);
      await repo.createChannel(
        channelName: name,
        channelHandle: handle,
        description: _descController.text.trim().isEmpty
            ? null
            : _descController.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Kanal oluşturuldu')));
      ref.invalidate(profileFeedProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Kanal oluşturulamadı: $e')));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF151C1E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.ondemand_video_outlined,
                    color: ChannelsProfileCardView.moduleAccent,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      "Yeni Kanal Oluştur",
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white54),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _nameController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: "Kanal adı",
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _handleController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: "Handle (@kullaniciadi)",
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _descController,
                style: const TextStyle(color: Colors.white),
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: "Açıklama (opsiyonel)",
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: ChannelsProfileCardView.moduleAccent,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: _submitting ? null : _submit,
                child: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text("Oluştur"),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UploadVideoDialog extends ConsumerStatefulWidget {
  final Channel channel;
  const _UploadVideoDialog({required this.channel});

  @override
  ConsumerState<_UploadVideoDialog> createState() => _UploadVideoDialogState();
}

class _UploadVideoDialogState extends ConsumerState<_UploadVideoDialog> {
  final _titleController = TextEditingController();
  final _descController = TextEditingController();
  Uint8List? _bytes;
  String? _fileName;
  bool _submitting = false;
  Uint8List? _thumbnailBytes;
  String? _thumbnailFileName;

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['mp4', 'webm'],
    );
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    setState(() {
      _bytes = bytes;
      _fileName = file.name;
    });
  }

  Future<void> _pickThumbnail() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
    );
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    setState(() {
      _thumbnailBytes = bytes;
      _thumbnailFileName = file.name;
    });
  }

  Future<void> _submit() async {
    if (_bytes == null || _fileName == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Video seçin')));
      return;
    }
    setState(() => _submitting = true);
    try {
      final repo = ref.read(socialRepositoryProvider);
      await repo.uploadChannelVideo(
        channelId: widget.channel.id,
        videoBytes: _bytes!,
        fileName: _fileName!,
        title: _titleController.text.trim().isEmpty
            ? null
            : _titleController.text.trim(),
        description: _descController.text.trim().isEmpty
            ? null
            : _descController.text.trim(),
        thumbnailBytes: _thumbnailBytes,
        thumbnailFileName: _thumbnailFileName,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Video yüklendi (işleniyor)')),
      );
      ref.invalidate(profileFeedProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Yüklenemedi: $e')));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF151C1E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.upload_file_outlined,
                    color: ChannelsProfileCardView.moduleAccent,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      "Video Yükle — ${widget.channel.name}",
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white54),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _titleController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: "Başlık",
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _descController,
                style: const TextStyle(color: Colors.white),
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: "Açıklama (opsiyonel)",
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: ChannelsProfileCardView.moduleAccent,
                  side: BorderSide(
                    color: ChannelsProfileCardView.moduleAccent.withValues(
                      alpha: 0.5,
                    ),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: const Icon(Icons.upload_file_outlined, size: 18),
                label: Text(_fileName ?? 'Video Seç (MP4/WebM)'),
                onPressed: _pickFile,
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white70,
                  side: const BorderSide(color: Colors.white24),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                icon: const Icon(Icons.image_outlined, size: 16),
                label: Text(
                  _thumbnailFileName ?? 'Thumbnail Seç (opsiyonel)',
                  style: const TextStyle(fontSize: 12),
                ),
                onPressed: _pickThumbnail,
              ),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: ChannelsProfileCardView.moduleAccent,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: _submitting ? null : _submit,
                child: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text("Yükle"),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================
// OYNATMA LİSTELERİ DİALOGU (seviye 1)
// ============================================================
class _PlaylistsDialog extends ConsumerStatefulWidget {
  final Channel channel;
  const _PlaylistsDialog({required this.channel});

  @override
  ConsumerState<_PlaylistsDialog> createState() => _PlaylistsDialogState();
}

class _PlaylistsDialogState extends ConsumerState<_PlaylistsDialog> {
  List<Map<String, dynamic>> _playlists = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final repo = ref.read(socialRepositoryProvider);
      final items = await repo.listChannelPlaylists(widget.channel.id);
      if (!mounted) return;
      setState(() {
        _playlists = items;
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

  Future<void> _openCreateDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _CreatePlaylistDialog(channel: widget.channel),
    );
    if (mounted) _load();
  }

  Future<void> _openPlaylistDetail(Map<String, dynamic> playlist) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) =>
          _PlaylistDetailDialog(channel: widget.channel, playlist: playlist),
    );
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF151C1E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 560, maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.playlist_play,
                    color: ChannelsProfileCardView.moduleAccent,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      "Oynatma Listeleri — ${widget.channel.name}",
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white54),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: ChannelsProfileCardView.moduleAccent,
                    side: BorderSide(
                      color: ChannelsProfileCardView.moduleAccent.withValues(
                        alpha: 0.5,
                      ),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text("Yeni Oynatma Listesi Oluştur"),
                  onPressed: _openCreateDialog,
                ),
              ),
            ),
            const SizedBox(height: 10),
            const Divider(color: Colors.white12, height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'Listeler alınamadı: $_error',
                          style: const TextStyle(
                            color: Colors.redAccent,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    )
                  : _playlists.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Henüz oynatma listesi yok.',
                          style: TextStyle(color: Colors.white54, fontSize: 13),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: _playlists.length,
                      separatorBuilder: (_, _) =>
                          const Divider(color: Colors.white12, height: 1),
                      itemBuilder: (_, i) {
                        final p = _playlists[i];
                        final name = p['playlist_name'] as String? ?? '';
                        final itemCount =
                            (p['item_count'] as num?)?.toInt() ?? 0;
                        return ListTile(
                          leading: const Icon(
                            Icons.playlist_play,
                            color: Colors.white54,
                            size: 20,
                          ),
                          title: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            '$itemCount video',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11,
                            ),
                          ),
                          trailing: const Icon(
                            Icons.chevron_right,
                            color: Colors.white38,
                            size: 18,
                          ),
                          onTap: () => _openPlaylistDetail(p),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CreatePlaylistDialog extends ConsumerStatefulWidget {
  final Channel channel;
  const _CreatePlaylistDialog({required this.channel});

  @override
  ConsumerState<_CreatePlaylistDialog> createState() =>
      _CreatePlaylistDialogState();
}

class _CreatePlaylistDialogState extends ConsumerState<_CreatePlaylistDialog> {
  final _nameController = TextEditingController();
  final _descController = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _nameController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Oynatma listesi adı zorunlu')),
      );
      return;
    }
    setState(() => _submitting = true);
    try {
      final repo = ref.read(socialRepositoryProvider);
      await repo.createPlaylist(
        channelId: widget.channel.id,
        playlistName: name,
        description: _descController.text.trim().isEmpty
            ? null
            : _descController.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Oynatma listesi oluşturuldu')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Oluşturulamadı: $e')));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF151C1E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.add,
                    color: ChannelsProfileCardView.moduleAccent,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      "Yeni Oynatma Listesi",
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white54),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _nameController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: "Liste adı",
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _descController,
                style: const TextStyle(color: Colors.white),
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: "Açıklama (opsiyonel)",
                  labelStyle: TextStyle(color: Colors.white54),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: ChannelsProfileCardView.moduleAccent,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: _submitting ? null : _submit,
                child: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text("Oluştur"),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================
// OYNATMA LİSTESİ DETAY DİALOGU (seviye 2)
// ============================================================
class _PlaylistDetailDialog extends ConsumerStatefulWidget {
  final Channel channel;
  final Map<String, dynamic> playlist;

  const _PlaylistDetailDialog({required this.channel, required this.playlist});

  @override
  ConsumerState<_PlaylistDetailDialog> createState() =>
      _PlaylistDetailDialogState();
}

class _PlaylistDetailDialogState extends ConsumerState<_PlaylistDetailDialog> {
  final List<LongVideoItem> _videos = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final repo = ref.read(socialRepositoryProvider);
      final out = await repo.listPlaylistItems(
        widget.playlist['playlist_id'] as String,
      );
      final items = (out['items'] as List?) ?? const [];
      final videos = items
          .whereType<Map>()
          .map((m) => LongVideoItem.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      if (!mounted) return;
      setState(() {
        _videos
          ..clear()
          ..addAll(videos);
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

  Future<void> _openAddVideoDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _AddVideoToPlaylistDialog(
        channel: widget.channel,
        playlistId: widget.playlist['playlist_id'] as String,
      ),
    );
    if (mounted) _load();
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
    final name = widget.playlist['playlist_name'] as String? ?? '';
    return Dialog(
      backgroundColor: const Color(0xFF151C1E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 580, maxWidth: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.playlist_play,
                    color: ChannelsProfileCardView.moduleAccent,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white54),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: ChannelsProfileCardView.moduleAccent,
                    side: BorderSide(
                      color: ChannelsProfileCardView.moduleAccent.withValues(
                        alpha: 0.5,
                      ),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text("Video Ekle"),
                  onPressed: _openAddVideoDialog,
                ),
              ),
            ),
            const SizedBox(height: 10),
            const Divider(color: Colors.white12, height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'Videolar alınamadı: $_error',
                          style: const TextStyle(
                            color: Colors.redAccent,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    )
                  : _videos.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Bu listede henüz video yok.',
                          style: TextStyle(color: Colors.white54, fontSize: 13),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: _videos.length,
                      separatorBuilder: (_, _) =>
                          const Divider(color: Colors.white12, height: 1),
                      itemBuilder: (_, i) {
                        final v = _videos[i];
                        return ListTile(
                          leading: v.thumbnailUrl.isNotEmpty
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Image.network(
                                    v.thumbnailUrl,
                                    width: 72,
                                    height: 40,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => Container(
                                      width: 72,
                                      height: 40,
                                      color: Colors.white10,
                                      child: const Icon(
                                        Icons.play_circle_outline,
                                        color: Colors.white24,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                                )
                              : Container(
                                  width: 72,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: Colors.white10,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Icon(
                                    Icons.play_circle_outline,
                                    color: Colors.white24,
                                    size: 18,
                                  ),
                                ),
                          title: Text(
                            v.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            '${formatCompactCount(v.viewCount)} görüntülenme',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11,
                            ),
                          ),
                          onTap: () => _openVideo(v),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================
// PLAYLİST'E VİDEO EKLEME DİALOGU
// ============================================================
class _AddVideoToPlaylistDialog extends ConsumerStatefulWidget {
  final Channel channel;
  final String playlistId;

  const _AddVideoToPlaylistDialog({
    required this.channel,
    required this.playlistId,
  });

  @override
  ConsumerState<_AddVideoToPlaylistDialog> createState() =>
      _AddVideoToPlaylistDialogState();
}

class _AddVideoToPlaylistDialogState
    extends ConsumerState<_AddVideoToPlaylistDialog> {
  final List<ChannelVideo> _videos = [];
  bool _loading = true;
  String? _error;
  String? _addingVideoId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final repo = ref.read(socialRepositoryProvider);
      final out = await repo.listChannelVideos(widget.channel.id, limit: 50);
      final items = (out['items'] as List?) ?? const [];
      final videos = items
          .whereType<Map>()
          .map((m) => ChannelVideo.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      if (!mounted) return;
      setState(() {
        _videos
          ..clear()
          ..addAll(videos);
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

  Future<void> _add(ChannelVideo video) async {
    setState(() => _addingVideoId = video.id);
    try {
      final repo = ref.read(socialRepositoryProvider);
      await repo.addPlaylistItem(
        playlistId: widget.playlistId,
        videoId: video.id,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Video listeye eklendi')));
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Eklenemedi: $e')));
      }
    } finally {
      if (mounted) setState(() => _addingVideoId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF151C1E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 520, maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.add,
                    color: ChannelsProfileCardView.moduleAccent,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      "Listeye Video Ekle",
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white54),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(color: Colors.white12, height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'Videolar alınamadı: $_error',
                          style: const TextStyle(
                            color: Colors.redAccent,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    )
                  : _videos.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Kanalda video yok.',
                          style: TextStyle(color: Colors.white54, fontSize: 13),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: _videos.length,
                      separatorBuilder: (_, _) =>
                          const Divider(color: Colors.white12, height: 1),
                      itemBuilder: (_, i) {
                        final v = _videos[i];
                        final adding = _addingVideoId == v.id;
                        return ListTile(
                          leading:
                              v.thumbnailUrl != null &&
                                  v.thumbnailUrl!.isNotEmpty
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Image.network(
                                    v.thumbnailUrl!,
                                    width: 72,
                                    height: 40,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => Container(
                                      width: 72,
                                      height: 40,
                                      color: Colors.white10,
                                      child: const Icon(
                                        Icons.play_circle_outline,
                                        color: Colors.white24,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                                )
                              : Container(
                                  width: 72,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: Colors.white10,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Icon(
                                    Icons.play_circle_outline,
                                    color: Colors.white24,
                                    size: 18,
                                  ),
                                ),
                          title: Text(
                            v.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          trailing: adding
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(
                                  Icons.add_circle_outline,
                                  color: Colors.white54,
                                  size: 20,
                                ),
                          onTap: adding ? null : () => _add(v),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
