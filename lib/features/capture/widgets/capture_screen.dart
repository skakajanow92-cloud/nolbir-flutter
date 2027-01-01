import 'dart:async';
import 'package:cross_file/cross_file.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../../core/camera/camera_engine.dart';
import '../../../core/camera/camera_models.dart';
import '../../../core/camera/camera_providers.dart';
import '../../../core/camera/watermark.dart';
import 'capture_preview_screen.dart';

Future<CaptureResult?> openCaptureScreen(
  BuildContext context, {
  CaptureMode mode = CaptureMode.both,
  String? watermarkText,
}) => Navigator.of(context).push<CaptureResult>(
  MaterialPageRoute(
    builder: (_) => CaptureScreen(mode: mode, watermarkText: watermarkText),
  ),
);

class CaptureScreen extends ConsumerStatefulWidget {
  final CaptureMode mode;
  final String? watermarkText;
  const CaptureScreen({
    super.key,
    this.mode = CaptureMode.both,
    this.watermarkText,
  });

  @override
  ConsumerState<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends ConsumerState<CaptureScreen>
    with WidgetsBindingObserver {
  late final CameraEngine _engine;
  bool _ready = false;
  bool _busy = false;
  String? _error;
  late bool _videoMode = widget.mode == CaptureMode.video;
  bool _recording = false;
  Timer? _limit;
  static const _maxDuration = Duration(seconds: 60);

  @override
  void initState() {
    super.initState();
    _engine = ref.read(cameraEngineProvider);
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && _recording) _shutter();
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
      final text = widget.watermarkText;
      await _engine.setWatermark(
        text == null ? null : await renderTextWatermark(text),
      );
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

  Future<void> _shutter() async {
    if (_busy) return;
    _busy = true;
    try {
      if (!_videoMode) {
        await _review(await _engine.takePhoto(), isVideo: false);
      } else if (!_recording) {
        final mic = await Permission.microphone.request();
        if (!mounted) return;
        if (!mic.isGranted) {
          _message('Mikrofon izni yok, video sessiz kaydedilecek.');
        }
        await _engine.startRecording(withAudio: mic.isGranted);
        if (!mounted) return;
        setState(() => _recording = true);
        _limit = Timer(_maxDuration, _shutter);
      } else {
        _limit?.cancel();
        setState(() => _recording = false);
        await _review(await _engine.stopRecording(), isVideo: true);
      }
    } catch (e) {
      _message('Çekim başarısız: $e');
    } finally {
      _busy = false;
    }
  }

  Future<void> _review(XFile file, {required bool isVideo}) async {
    if (!mounted) return;
    final accepted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CapturePreviewScreen(file: file, isVideo: isVideo),
      ),
    );
    if (accepted == true && mounted) {
      Navigator.of(context).pop(CaptureResult(file, isVideo: isVideo));
    }
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _switch() async {
    if (_busy || _recording) return;
    _busy = true;
    try {
      await _engine.switchCamera();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Kamera değiştirilemedi: $e')));
      }
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    _limit?.cancel();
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
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white),
                        ),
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
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.mode == CaptureMode.both && !_recording)
                            SegmentedButton<bool>(
                              style: SegmentedButton.styleFrom(
                                backgroundColor: Colors.black54,
                                foregroundColor: Colors.white,
                              ),
                              segments: const [
                                ButtonSegment(
                                  value: false,
                                  label: Text('Foto'),
                                ),
                                ButtonSegment(
                                  value: true,
                                  label: Text('Video'),
                                ),
                              ],
                              selected: {_videoMode},
                              onSelectionChanged: (s) =>
                                  setState(() => _videoMode = s.first),
                            ),
                          const SizedBox(height: 12),
                          IconButton(
                            iconSize: 76,
                            icon: Icon(
                              _recording
                                  ? Icons.stop_circle
                                  : _videoMode
                                  ? Icons.fiber_manual_record
                                  : Icons.circle_outlined,
                              color: _videoMode ? Colors.red : Colors.white,
                            ),
                            onPressed: _shutter,
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_ready && !_recording)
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
