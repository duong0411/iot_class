// Biên dịch native/face_engine (C++) và liên kết tĩnh với ncnn cho từng nền tảng.
// Flutter tự chạy file này khi build Android và iOS.
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

const _version = '20261020';

// SHA-256 của các gói phát hành chính thức tại github.com/Tencent/ncnn.
const _sha256 = {
  'android': '62a9edb493ceb42a5c9cbf2d3a79b3f44bff06c625134ffb64d183dcc42c25fc',
  'ios': 'a9f64778720a6932cd03ae224d5a8fab5ceb58294b692a1b8c9f97eaa05481be',
  'ios-simulator': 'dd842be6f9b6688652c916be74e6e40ba431f3a009d1360d6ff34fdb8701d6e4',
};

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    final code = input.config.code;
    final target = _targetFor(code);
    // Nền tảng chưa hỗ trợ: app vẫn build được, FaceEngine sẽ báo không khả dụng.
    if (target == null) return;

    final ncnn = await _prepare(input.packageRoot.resolve('.dart_tool/ncnn/'), target);
    final android = code.targetOS == OS.android;
    await CBuilder.library(
      name: 'face_engine',
      assetName: 'core/face/face_bindings.dart',
      language: Language.cpp,
      std: 'c++14',
      cppLinkStdLib: android ? 'c++_static' : null,
      sources: ['native/face_engine/face_engine.cpp'],
      includes: ['native/face_engine', ncnn.resolve('include/').toFilePath()],
      libraryDirectories: [ncnn.resolve('lib/').toFilePath()],
      libraries: [
        'ncnn',
        if (code.targetOS == OS.iOS) 'openmp',
        if (android) ...['android', 'jnigraphics', 'log'],
      ],
      flags: [
        '-fvisibility=hidden',
        if (android) ...['-fopenmp', '-static-openmp', '-Wl,--exclude-libs,ALL', '-Wl,--gc-sections', '-Wl,-s'],
      ],
    ).run(input: input, output: output);
  });
}

class _Target {
  final String archive;
  final String prefix; // thư mục trong zip chứa include/ và lib/
  final bool apple;
  const _Target(this.archive, this.prefix, {this.apple = false});
}

_Target? _targetFor(CodeConfig code) {
  if (code.targetOS == OS.android) {
    final abi = {
      Architecture.arm64: 'arm64-v8a',
      Architecture.arm: 'armeabi-v7a',
      Architecture.x64: 'x86_64',
      Architecture.ia32: 'x86',
    }[code.targetArchitecture];
    return abi == null ? null : _Target('android', 'ncnn-$_version-android/$abi/');
  }
  if (code.targetOS == OS.iOS) {
    return _Target(code.iOS.targetSdk == IOSSdk.iPhoneSimulator ? 'ios-simulator' : 'ios', '', apple: true);
  }
  return null;
}

/// Tải (một lần), kiểm tra mã băm rồi giải nén phần cần dùng.
Future<Uri> _prepare(Uri cache, _Target t) async {
  final sha = _sha256[t.archive]!;
  final id = t.apple ? t.archive : t.prefix.replaceAll('/', '_');
  final dir = Directory.fromUri(cache.resolve('$id-${sha.substring(0, 8)}/'));
  if (dir.existsSync()) return dir.uri;
  await Directory.fromUri(cache).create(recursive: true);

  final name = 'ncnn-$_version-${t.archive}.zip';
  final zip = File.fromUri(cache.resolve(name));
  if (!zip.existsSync() || sha256.convert(await zip.readAsBytes()).toString() != sha) {
    final bytes = await _download('https://github.com/Tencent/ncnn/releases/download/$_version/$name');
    final got = sha256.convert(bytes).toString();
    if (got != sha) throw StateError('$name sai mã băm: $got');
    await zip.writeAsBytes(bytes, flush: true);
  }

  final tmp = Directory.fromUri(cache).createTempSync('tmp_');
  for (final f in ZipDecoder().decodeBytes(await zip.readAsBytes())) {
    if (!f.isFile || f.isSymbolicLink) continue;
    final path = _outputPath(f.name, t);
    if (path == null) continue;
    if (path.split('/').contains('..')) throw StateError('Đường dẫn không hợp lệ: ${f.name}');
    final out = File.fromUri(tmp.uri.resolve(path));
    await out.create(recursive: true);
    await out.writeAsBytes(f.content);
  }
  try {
    tmp.renameSync(dir.path);
  } on FileSystemException {
    if (!dir.existsSync()) rethrow; // tiến trình khác đã chuẩn bị xong
    tmp.deleteSync(recursive: true);
  }
  return dir.uri;
}

String? _outputPath(String name, _Target t) {
  if (t.apple) {
    final m = RegExp(r'^(ncnn|openmp)\.framework/Versions/A/(.+)$').firstMatch(name);
    if (m == null) return null;
    final rest = m[2]!;
    if (rest == m[1]) return 'lib/lib${m[1]}.a';
    return rest.startsWith('Headers/ncnn/') ? 'include/${rest.substring(13)}' : null;
  }
  if (!name.startsWith(t.prefix)) return null;
  final rest = name.substring(t.prefix.length);
  if (rest.startsWith('include/ncnn/')) return 'include/${rest.substring(13)}';
  return rest == 'lib/libncnn.a' ? rest : null;
}

Future<List<int>> _download(String url) async {
  final client = HttpClient();
  try {
    for (var attempt = 1; ; attempt++) {
      try {
        final res = await (await client.getUrl(Uri.parse(url))).close();
        if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}', uri: Uri.parse(url));
        final out = BytesBuilder(copy: false);
        await res.forEach(out.add);
        return out.takeBytes();
      } on IOException {
        if (attempt == 3) rethrow;
        await Future<void>.delayed(Duration(seconds: 2 * attempt));
      }
    }
  } finally {
    client.close();
  }
}
