import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/core/camera/camera_api.g.dart',
    kotlinOut:
        'android/app/src/main/kotlin/biz/nolbir/app/camera/CameraApi.g.kt',
    kotlinOptions: KotlinOptions(package: 'biz.nolbir.app.camera'),
    dartPackageName: 'nolbir',
  ),
)
enum CameraLens { back, front }

@HostApi()
abstract class CameraHostApi {
  /// Kamerayı açar, gerçekte açılan lensi döner.
  @async
  CameraLens start(CameraLens lens);

  @async
  CameraLens switchCamera();

  void stop();

  /// Sonraki açılışta kullanılacak filigran (PNG). null ise filigran yok.
  void setWatermark(Uint8List? png);

  /// Çekilen fotoğrafın dosya yolunu döner.
  @async
  String takePhoto();

  void startRecording(bool withAudio);

  /// Kaydı bitirir, video dosyasının yolunu döner.
  @async
  String stopRecording();
}
