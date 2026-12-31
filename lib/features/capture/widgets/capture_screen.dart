import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../../core/camera/camera_engine.dart';
import '../../../core/camera/camera_models.dart';
import '../../../core/camera/camera_providers.dart';

Future<void> openCaptureScreen(BuildContext context) => Navigator.of(context)
    .push<void>(MaterialPageRoute(builder: (_) => const CaptureScreen()));

class CaptureScreen extends ConsumerStatefulWidget {
  const CaptureScreen({super.key});

  @override
  ConsumerState<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends ConsumerState<CaptureScreen>
    with WidgetsBindingObserver {
  late final CameraEngine _engine;
  bool _ready = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _engine = ref.read(cameraEngineProvider);
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Kullanıcı ayarlardan izin verip dönerse tekrar dene.
    if (state == AppLifecycleState.resumed && !_ready && _error != null) {
      _start(request: false);
    }
  }

  Future<void> _start({bool request = true}) async {
    if (_busy) return;
    _busy = true;
    try {
      if (!_engine.isSupported) {
        _error = 'Kamera bu platformda henüz desteklenmiyor.';
        return;
      }
      final status = request
          ? await Permission.camera.request()
          : await Permission.camera.status;
      if (!mounted) return;
      if (!status.isGranted) {
        _error = 'Kamera izni verilmedi.';
        return;
      }
      await _engine.start(CameraFacing.back);
      if (!mounted) {
        await _engine.stop();
        return;
      }
      _ready = true;
      _error = null;
    } catch (e) {
      _error = 'Kamera açılamadı: $e';
    } finally {
      _busy = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _switch() async {
    if (_busy) return;
    _busy = true;
    try {
      await _engine.switchCamera();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Kamera değiştirilemedi: $e')));
      }
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _engine.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_ready)
            _engine.buildPreview()
          else
            Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white)),
                        if (_engine.isSupported)
                          TextButton(
                            onPressed: openAppSettings,
                            child: const Text('Ayarları aç'),
                          ),
                      ],
                    ),
            ),
          SafeArea(
            child: Stack(
              children: [
                Align(
                  alignment: Alignment.topLeft,
                  child: IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
                if (_ready)
                  Align(
                    alignment: Alignment.bottomRight,
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: IconButton.filled(
                        icon: const Icon(Icons.cameraswitch),
                        onPressed: _switch,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
