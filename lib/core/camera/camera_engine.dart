import 'package:flutter/widgets.dart';
import 'camera_models.dart';

/// Tüm platform motorlarının uyduğu ortak sözleşme.
abstract class CameraEngine {
  bool get isSupported;
  Future<CameraFacing> start(CameraFacing facing);
  Future<CameraFacing> switchCamera();
  Future<void> stop();
  Widget buildPreview();
}
