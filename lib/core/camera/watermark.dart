import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/painting.dart';

/// Yazıyı şeffaf bir PNG'ye çevirir. Boyutlandırmayı native taraf yapar.
Future<Uint8List> renderTextWatermark(String text) async {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: const TextStyle(
        color: Color(0xCCFFFFFF),
        fontSize: 96,
        fontWeight: FontWeight.w700,
        shadows: [Shadow(color: Color(0x99000000), blurRadius: 8)],
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  const pad = 12.0;
  final recorder = ui.PictureRecorder();
  painter.paint(ui.Canvas(recorder), const Offset(pad, pad));
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (painter.width + pad * 2).ceil(),
    (painter.height + pad * 2).ceil(),
  );
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  image.dispose();
  painter.dispose();
  return data!.buffer.asUint8List();
}
