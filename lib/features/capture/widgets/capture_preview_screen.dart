import 'package:cross_file/cross_file.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Çekim sonrası "Kullan / Tekrar çek" ekranı. Kullan seçilirse true döner.
class CapturePreviewScreen extends StatefulWidget {
  final XFile file;
  final bool isVideo;
  const CapturePreviewScreen({
    super.key,
    required this.file,
    required this.isVideo,
  });

  @override
  State<CapturePreviewScreen> createState() => _CapturePreviewScreenState();
}

class _CapturePreviewScreenState extends State<CapturePreviewScreen> {
  Player? _player;
  VideoController? _controller;
  late final _bytes = widget.isVideo ? null : widget.file.readAsBytes();

  @override
  void initState() {
    super.initState();
    if (widget.isVideo) {
      final player = Player();
      _player = player;
      _controller = VideoController(player);
      player.setPlaylistMode(PlaylistMode.loop);
      player.open(Media(widget.file.path));
    }
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: widget.isVideo
                  ? Video(controller: _controller!)
                  : FutureBuilder(
                      future: _bytes,
                      builder: (_, snapshot) => snapshot.hasData
                          ? Center(child: Image.memory(snapshot.data!))
                          : const Center(child: CircularProgressIndicator()),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Tekrar çek'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Kullan'),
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
