import 'package:cross_file/cross_file.dart';

enum CameraFacing { back, front }

/// Çekim ekranının hangi türlere izin verdiği.
enum CaptureMode { photo, video, both }

class CaptureResult {
  final XFile file;
  final bool isVideo;
  const CaptureResult(this.file, {required this.isVideo});
}
