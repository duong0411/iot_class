import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'face_engine.dart';

/// Nhận kết quả của từng khung hình; `snapshot` trả về ảnh JPEG của đúng khung đó.
typedef FaceResultHandler = Future<void> Function(FaceResult result, Future<Uint8List> Function() snapshot);

/// Mở camera trước và đưa từng khung hình qua [FaceEngine], mỗi lần một khung.
class FaceCamera extends ChangeNotifier with WidgetsBindingObserver {
  FaceCamera({required this.onResult});

  /// Trả về Future để khung tiếp theo chỉ được xử lý khi xong việc này.
  final FaceResultHandler onResult;

  CameraController? _controller;
  CameraController? get controller => _controller;
  bool get isReady => _controller?.value.isInitialized ?? false;

  String? _error;
  String? get error => _error;

  FaceEngine? _engine;
  bool _busy = false, _disposed = false, _starting = false;

  Future<void> start() async {
    if (_starting || _disposed || _controller != null) return;
    _starting = true;
    _error = null;
    _notify();
    CameraController? c;
    try {
      _engine = await FaceEngine.instance();
      final cameras = await availableCameras();
      if (cameras.isEmpty) throw const FaceEngineException('Điện thoại không có camera');
      final camera = cameras.firstWhere((c) => c.lensDirection == CameraLensDirection.front, orElse: () => cameras.first);
      c = CameraController(
        camera,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: Platform.isIOS ? ImageFormatGroup.bgra8888 : ImageFormatGroup.yuv420,
      );
      await c.initialize();
      if (_disposed) {
        await c.dispose();
        return;
      }
      _controller = c;
      await c.startImageStream(_onImage);
    } on CameraException catch (e) {
      _error = e.code.contains('AccessDenied') || e.code.contains('AccessRestricted')
          ? 'Hãy cho phép ứng dụng dùng camera trong phần Cài đặt của điện thoại.'
          : 'Không mở được camera. Vui lòng thử lại.';
    } on FaceEngineException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = 'Không mở được camera. Vui lòng thử lại.';
    } finally {
      _starting = false;
    }
    if (_error != null && c != null) {
      _controller = null;
      unawaited(c.dispose().catchError((_) {}));
    }
    _notify();
  }

  Future<void> stop() async {
    final c = _controller;
    _controller = null;
    _notify();
    try {
      await c?.dispose();
    } catch (_) {}
  }

  Future<void> _onImage(CameraImage image) async {
    final engine = _engine, c = _controller;
    if (_busy || engine == null || c == null) return;
    final frame = _toFrame(image, c);
    if (frame == null) return;
    _busy = true;
    try {
      final result = await engine.process(frame);
      if (!_disposed && _controller == c) await onResult(result, engine.snapshot);
    } catch (_) {
      // Bỏ khung hình lỗi, khung sau sẽ thử lại.
    } finally {
      _busy = false;
    }
  }

  FaceFrame? _toFrame(CameraImage im, CameraController c) {
    final p = im.planes;
    final w = im.width, h = im.height;
    if (im.format.group == ImageFormatGroup.bgra8888) {
      if (p[0].bytes.length < p[0].bytesPerRow * (h - 1) + w * 4) return null;
      // iOS thường trả ảnh đã đứng; chỉ xoay khi khung hình còn nằm ngang.
      return FaceFrame(planes: [p[0].bytes], width: w, height: h, stride0: p[0].bytesPerRow,
          format: FaceImageFormat.bgra, rotation: w > h ? c.description.sensorOrientation : 0);
    }
    if (p.length != 3) return null;
    final step = p[1].bytesPerPixel ?? 1, stride = p[1].bytesPerRow;
    final needUv = stride * (h ~/ 2 - 1) + (w ~/ 2 - 1) * step + 1;
    if (p[0].bytes.length < p[0].bytesPerRow * (h - 1) + w ||
        p[1].bytes.length < needUv ||
        p[2].bytes.length < needUv ||
        p[2].bytesPerRow != stride) {
      return null;
    }
    final device = switch (c.value.deviceOrientation) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 90,
      DeviceOrientation.portraitDown => 180,
      DeviceOrientation.landscapeRight => 270,
    };
    final sensor = c.description.sensorOrientation;
    final front = c.description.lensDirection == CameraLensDirection.front;
    return FaceFrame(
      planes: [p[0].bytes, p[1].bytes, p[2].bytes],
      width: w,
      height: h,
      stride0: p[0].bytesPerRow,
      strideUv: stride,
      pixelStrideUv: step,
      format: FaceImageFormat.yuv420,
      rotation: (front ? sensor + device : sensor - device + 360) % 360,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      start();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      stop();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _controller?.dispose().catchError((_) {});
    _controller = null;
    super.dispose();
  }
}
