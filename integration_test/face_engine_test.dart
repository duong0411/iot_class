// Chạy engine C++ thật trên thiết bị:
//   flutter test integration_test/face_engine_test.dart -d <thiết bị>
import 'dart:io';
import 'dart:typed_data';
import 'package:alot/core/face/face_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

FaceFrame rgb(Uint8List bytes, int w, int h, {int rotation = 0}) =>
    FaceFrame(planes: [bytes], width: w, height: h, stride0: w * 3, format: FaceImageFormat.rgb, rotation: rotation);

double dot(Float32List a, Float32List b) {
  var s = 0.0;
  for (var i = 0; i < a.length; i++) {
    s += a[i] * b[i];
  }
  return s;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('ảnh trống không có khuôn mặt, ảnh sai kích thước báo lỗi', () async {
    final e = await FaceEngine.instance();
    expect((await e.process(rgb(Uint8List(320 * 240 * 3), 320, 240))).faceCount, 0);
    expect(e.process(rgb(Uint8List(30), 5, 2)), throwsA(isA<FaceEngineException>()));
  });

  // adb push a1.rgb, a2.rgb (cùng người), b1.rgb (người khác) vào thư mục này,
  // ảnh RGB thô 320x320. Không đưa ảnh người thật vào repo.
  const dir = '/data/local/tmp/faces';
  test('cùng người khớp, khác người không khớp, mọi góc xoay và YUV cho cùng kết quả', () async {
    final e = await FaceEngine.instance();
    Uint8List load(String n) => File('$dir/$n.rgb').readAsBytesSync();
    final a = load('a1');
    final ra = await e.process(rgb(a, 320, 320));
    final jpeg = await e.snapshot();
    expect(jpeg.sublist(0, 3), [0xff, 0xd8, 0xff]);
    expect(jpeg.length, lessThan(200000));
    final sw = Stopwatch()..start();
    for (var i = 0; i < 10; i++) {
      await e.process(rgb(a, 320, 320));
    }
    // ignore: avoid_print
    print('trung bình ${sw.elapsedMilliseconds / 10} ms/khung, jpeg ${jpeg.length}');
    final rb = await e.process(rgb(load('a2'), 320, 320));
    final rc = await e.process(rgb(load('b1'), 320, 320));
    // ignore: avoid_print
    print('same ${dot(ra.embedding!, rb.embedding!)} diff ${dot(ra.embedding!, rc.embedding!)} '
        'yaw ${ra.yaw} sharp ${ra.sharpness} bright ${ra.brightness} box ${ra.w}x${ra.h}');
    expect(dot(ra.embedding!, rb.embedding!), greaterThan(0.42));
    expect(dot(ra.embedding!, rc.embedding!), lessThan(0.3));

    // Ảnh camera nằm nghiêng: xoay ngược rồi nhờ engine xoay lại.
    const n = 320;
    for (final rot in [90, 180, 270]) {
      final t = Uint8List(a.length);
      for (var y = 0; y < n; y++) {
        for (var x = 0; x < n; x++) {
          final (sx, sy) = switch (rot) { 90 => (y, n - 1 - x), 180 => (n - 1 - x, n - 1 - y), _ => (n - 1 - y, x) };
          final src = rot == 180 ? (sy * n + sx) * 3 : ((n - 1 - sy) * n + (n - 1 - sx)) * 3;
          final d = (y * n + x) * 3;
          t[d] = a[src];
          t[d + 1] = a[src + 1];
          t[d + 2] = a[src + 2];
        }
      }
      final r = await e.process(rgb(t, n, n, rotation: rot));
      expect(r.embedding, isNotNull, reason: 'xoay $rot');
      expect(dot(ra.embedding!, r.embedding!), greaterThan(0.98), reason: 'xoay $rot');
    }

    // YUV420 kiểu Android: UV xen kẽ (pixel stride 2) và có đệm cuối dòng.
    const s = 352;
    final yy = Uint8List(s * n), uv = Uint8List(s * n ~/ 2);
    int c8(double v) => v.round().clamp(0, 255);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        final i = (y * n + x) * 3, r = a[i], g = a[i + 1], b = a[i + 2];
        yy[y * s + x] = c8(.299 * r + .587 * g + .114 * b);
        if (y.isEven && x.isEven) {
          uv[y ~/ 2 * s + x] = c8(-.169 * r - .331 * g + .5 * b + 128);
          uv[y ~/ 2 * s + x + 1] = c8(.5 * r - .419 * g - .081 * b + 128);
        }
      }
    }
    final ry = await e.process(FaceFrame(
      planes: [yy, uv, Uint8List.sublistView(uv, 1)],
      width: n, height: n, stride0: s, strideUv: s, pixelStrideUv: 2, format: FaceImageFormat.yuv420,
    ));
    expect(dot(ra.embedding!, ry.embedding!), greaterThan(0.95));
  }, skip: !File('$dir/a1.rgb').existsSync());
}
