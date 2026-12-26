import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'face_bindings.dart';

enum FaceImageFormat { yuv420, bgra, rgb }

/// Một khung hình camera, đã chép khỏi bộ đệm của camera để gửi sang isolate.
class FaceFrame {
  final List<TransferableTypedData> planes;
  final int width, height, stride0, strideUv, pixelStrideUv, rotation;
  final FaceImageFormat format;

  FaceFrame({
    required List<Uint8List> planes,
    required this.width,
    required this.height,
    required this.stride0,
    this.strideUv = 0,
    this.pixelStrideUv = 1,
    required this.format,
    this.rotation = 0,
  }) : planes = [for (final p in planes) TransferableTypedData.fromList([p])];
}

class FaceResult {
  final int faceCount;
  final double x, y, w, h, yaw, roll, brightness, sharpness;
  final Float32List? embedding;

  const FaceResult({
    this.faceCount = 0,
    this.x = 0,
    this.y = 0,
    this.w = 0,
    this.h = 0,
    this.yaw = 0,
    this.roll = 0,
    this.brightness = 0,
    this.sharpness = 0,
    this.embedding,
  });
}

class FaceEngineException implements Exception {
  final String message;
  const FaceEngineException(this.message);
  @override
  String toString() => message;
}

/// Chạy YuNet + SFace IR50 trong isolate riêng để giao diện không bị giật.
class FaceEngine {
  FaceEngine._(this._isolate, this._commands, this._replies);

  final Isolate _isolate;
  final SendPort _commands;
  final ReceivePort _replies;
  final Map<int, Completer<Object>> _pending = {};
  int _nextId = 0;

  static Future<FaceEngine>? _shared;

  /// Model chỉ nạp một lần rồi dùng lại cho mọi màn hình.
  static Future<FaceEngine> instance() {
    return _shared ??= _start().onError<Object>((e, s) {
      _shared = null; // cho phép thử lại
      Error.throwWithStackTrace(e, s);
    });
  }

  static Future<FaceEngine> _start() async {
    const dir = 'assets/models';
    final params = [await rootBundle.loadString('$dir/yunet.param'), await rootBundle.loadString('$dir/sface_ir50_int8.param')];
    final bins = [
      for (final n in ['yunet', 'sface_ir50_int8'])
        TransferableTypedData.fromList([Uint8List.sublistView(await rootBundle.load('$dir/$n.bin'))]),
    ];
    final replies = ReceivePort();
    final ready = Completer<SendPort>();
    late final FaceEngine engine;
    replies.listen((msg) {
      if (msg is SendPort) {
        ready.complete(msg);
      } else if (msg is String) {
        ready.completeError(FaceEngineException(msg));
      } else if (msg is (int, Object)) {
        final c = engine._pending.remove(msg.$1);
        final r = msg.$2;
        r is String ? c?.completeError(FaceEngineException(r)) : c?.complete(r);
      }
    });
    final isolate = await Isolate.spawn(_worker, (replies.sendPort, params, bins), debugName: 'face-engine');
    try {
      engine = FaceEngine._(isolate, await ready.future, replies);
      return engine;
    } catch (_) {
      replies.close();
      isolate.kill();
      rethrow;
    }
  }

  Future<FaceResult> process(FaceFrame frame, {bool embedding = true}) async =>
      await _send((id) => (id, frame, embedding)) as FaceResult;

  /// Ảnh JPEG của khung hình vừa xử lý xong.
  Future<Uint8List> snapshot() async => await _send((id) => id) as Uint8List;

  Future<Object> _send(Object Function(int id) command) {
    final id = _nextId++;
    final c = _pending[id] = Completer<Object>();
    _commands.send(command(id));
    return c.future;
  }

  /// Giải phóng engine; chỉ dùng trong test.
  Future<void> close() async {
    _shared = null;
    _commands.send(null);
    _replies.close();
    _isolate.kill(priority: Isolate.beforeNextEvent);
  }
}

void _worker((SendPort, List<String>, List<TransferableTypedData>) args) {
  final (out, params, bins) = args;
  final Pointer<Void> engine;
  try {
    final strings = [for (final p in params) p.toNativeUtf8()];
    // ncnn tham chiếu trực tiếp vùng nhớ này nên không giải phóng khi engine còn chạy.
    final data = [for (final b in bins) _copy(b.materialize().asUint8List())];
    engine = feCreate(strings[0], data[0], strings[1], data[1], 4);
    strings.forEach(malloc.free);
    if (engine == nullptr) {
      data.forEach(malloc.free);
      out.send('Không khởi động được nhận diện khuôn mặt');
      return;
    }
  } catch (_) {
    out.send('Điện thoại này chưa hỗ trợ nhận diện khuôn mặt');
    return;
  }

  final image = malloc<FeImage>();
  final result = malloc<FeResult>();
  final commands = ReceivePort();
  out.send(commands.sendPort);
  commands.listen((msg) {
    if (msg == null) {
      feDestroy(engine);
      commands.close();
      return;
    }
    if (msg is int) {
      out.send((msg, _jpeg(engine) ?? 'Không chụp được ảnh'));
      return;
    }
    final (int id, FaceFrame f, bool want) = msg as (int, FaceFrame, bool);
    final planes = <Pointer<Uint8>>[];
    try {
      for (final p in f.planes) {
        planes.add(_copy(p.materialize().asUint8List()));
      }
      image.ref
        ..plane0 = planes[0]
        ..plane1 = planes.length > 1 ? planes[1] : nullptr
        ..plane2 = planes.length > 2 ? planes[2] : nullptr
        ..width = f.width
        ..height = f.height
        ..stride0 = f.stride0
        ..strideUv = f.strideUv
        ..pixelStrideUv = f.pixelStrideUv
        ..format = f.format.index
        ..rotation = f.rotation;
      final code = feProcess(engine, image, want ? 1 : 0, result);
      if (code != 0) {
        out.send((id, 'Không đọc được hình từ camera'));
        return;
      }
      final r = result.ref;
      out.send((
        id,
        FaceResult(
          faceCount: r.faceCount,
          x: r.x,
          y: r.y,
          w: r.w,
          h: r.h,
          yaw: r.yaw,
          roll: r.roll,
          brightness: r.brightness,
          sharpness: r.sharpness,
          embedding: r.hasEmbedding == 0
              ? null
              : Float32List.fromList([for (var i = 0; i < faceEmbeddingSize; i++) r.embedding[i]]),
        ),
      ));
    } catch (_) {
      out.send((id, 'Không đọc được hình từ camera'));
    } finally {
      planes.forEach(malloc.free);
    }
  });
}

Uint8List? _jpeg(Pointer<Void> engine) {
  const side = 480;
  final rgb = malloc<Uint8>(side * side * 3);
  final size = malloc<Int32>(2);
  try {
    if (feSnapshot(engine, side, rgb, size, size + 1) != 0) return null;
    final w = size[0], h = size[1];
    final image = img.Image.fromBytes(
        width: w, height: h, bytes: Uint8List.fromList(rgb.asTypedList(w * h * 3)).buffer, numChannels: 3);
    return img.encodeJpg(image, quality: 80);
  } finally {
    malloc.free(rgb);
    malloc.free(size);
  }
}

Pointer<Uint8> _copy(Uint8List bytes) {
  final p = malloc<Uint8>(bytes.length);
  p.asTypedList(bytes.length).setAll(0, bytes);
  return p;
}
