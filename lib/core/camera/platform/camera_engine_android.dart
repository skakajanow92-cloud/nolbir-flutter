import 'dart:typed_data';
import 'package:cross_file/cross_file.dart';
import 'package:flutter/widgets.dart';
import '../camera_api.g.dart';
import '../camera_engine.dart';
import '../camera_models.dart';

class AndroidCameraEngine implements CameraEngine {
  static const _viewType = 'biz.nolbir.app/camera_preview';
  final CameraHostApi _api = CameraHostApi();

  @override
  bool get isSupported => true;

  @override
  Future<CameraFacing> start(CameraFacing facing) async {
    final lens = facing == CameraFacing.front
        ? CameraLens.front
        : CameraLens.back;
    return _toFacing(await _api.start(lens));
  }

  @override
  Future<CameraFacing> switchCamera() async =>
      _toFacing(await _api.switchCamera());

  @override
  Future<void> stop() => _api.stop();

  @override
  Future<XFile> takePhoto() async => XFile(await _api.takePhoto());

  @override
  Future<void> startRecording({required bool withAudio}) =>
      _api.startRecording(withAudio);

  @override
  Future<XFile> stopRecording() async => XFile(await _api.stopRecording());

  @override
  Future<void> setWatermark(Uint8List? png) => _api.setWatermark(png);

  @override
  Widget buildPreview() => const AndroidView(
    viewType: _viewType,
    layoutDirection: TextDirection.ltr,
  );

  CameraFacing _toFacing(CameraLens lens) =>
      lens == CameraLens.front ? CameraFacing.front : CameraFacing.back;
}
