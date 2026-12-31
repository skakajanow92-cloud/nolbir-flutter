import 'package:flutter/widgets.dart';
import '../camera_engine.dart';
import '../camera_models.dart';

/// Web ve masaüstü motorları yazılana kadar kullanılır.
class UnsupportedCameraEngine implements CameraEngine {
  @override
  bool get isSupported => false;

  @override
  Future<CameraFacing> start(CameraFacing facing) =>
      throw UnsupportedError('Kamera bu platformda henüz desteklenmiyor');

  @override
  Future<CameraFacing> switchCamera() => start(CameraFacing.back);

  @override
  Future<void> stop() async {}

  @override
  Widget buildPreview() => const SizedBox.shrink();
}
