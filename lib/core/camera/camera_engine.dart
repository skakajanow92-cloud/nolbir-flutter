import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/widgets.dart';
import 'camera_models.dart';

/// Tüm platform motorlarının uyduğu ortak sözleşme.
abstract class CameraEngine {
  bool get isSupported;
  Future<CameraFacing> start(CameraFacing facing);
  Future<CameraFacing> switchCamera();
  Future<void> stop();
  Future<XFile> takePhoto();
  Future<void> startRecording({required bool withAudio});
  Future<XFile> stopRecording();
  Future<void> setWatermark(Uint8List? png);
  Widget buildPreview();
}
