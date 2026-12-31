import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'camera_engine.dart';
import 'platform/camera_engine_android.dart';
import 'platform/camera_engine_unsupported.dart';

final cameraEngineProvider = Provider<CameraEngine>((ref) {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return AndroidCameraEngine();
  }
  return UnsupportedCameraEngine();
});
