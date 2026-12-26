import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../../core/face/face_camera.dart';
import '../../../core/face/face_engine.dart';
import '../../../core/providers/device_provider.dart';
import '../../../core/providers/student_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../widgets/attendance_ui.dart';

/// Nhìn vào camera: nhận ra học sinh, ghi điểm danh, mở cửa. Quét liên tục cho nhiều người.
class FaceCheckInScreen extends StatefulWidget {
  /// Chỉ thay trong test.
  final FaceCamera Function(FaceResultHandler onResult)? cameraBuilder;
  const FaceCheckInScreen({super.key, this.cameraBuilder});

  @override
  State<FaceCheckInScreen> createState() => _FaceCheckInScreenState();
}

class _FaceCheckInScreenState extends State<FaceCheckInScreen> {
  static const _repeatGap = Duration(seconds: 30);

  late final FaceCamera _camera = widget.cameraBuilder?.call(_onResult) ?? FaceCamera(onResult: _onResult);
  final Map<String, DateTime> _recent = {};
  String _hint = 'Đưa khuôn mặt vào khung';
  String? _candidate;
  int _hits = 0, _unknown = 0;
  ({String name, DateTime time, bool door})? _success;
  Timer? _successTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(_camera);
    unawaited(WakelockPlus.enable().catchError((_) {}));
    _camera.start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(_camera);
    unawaited(WakelockPlus.disable().catchError((_) {}));
    _successTimer?.cancel();
    _camera.dispose();
    super.dispose();
  }

  void _setHint(String text) {
    if (mounted && _hint != text) setState(() => _hint = text);
  }

  Future<void> _onResult(FaceResult r, Future<Uint8List> Function() snapshot) async {
    if (!mounted || _success != null) return;
    final embedding = r.embedding;
    final problem = r.faceCount == 0 || embedding == null
        ? 'Đưa khuôn mặt vào khung'
        : r.w < 0.22
            ? 'Tiến lại gần hơn'
            : r.brightness < 40
                ? 'Hơi tối, hãy ra chỗ sáng hơn'
                : r.yaw.abs() > 0.5 || r.roll.abs() > 25
                    ? 'Nhìn thẳng vào camera'
                    : null;
    if (problem != null) {
      _candidate = null;
      _hits = _unknown = 0;
      return _setHint(problem);
    }

    final students = context.read<StudentProvider>();
    final match = students.matchFace(embedding!);
    if (match == null) {
      _candidate = null;
      _hits = 0;
      _unknown++;
      return _setHint(_unknown < 6 ? 'Giữ yên một chút' : 'Chưa nhận ra bạn. Hãy nhờ giáo viên đăng ký khuôn mặt.');
    }
    _unknown = 0;
    final id = match.student.id;
    final last = _recent[id];
    if (last != null && DateTime.now().difference(last) < _repeatGap) {
      return _setHint('${match.student.name} đã điểm danh');
    }
    // Cần hai khung hình liên tiếp cùng một người mới mở cửa.
    _hits = _candidate == id ? _hits + 1 : 1;
    _candidate = id;
    if (_hits < 2) return _setHint('Giữ yên một chút');
    _hits = 0;
    _candidate = null;

    final door = context.read<DeviceProvider>().openDoorForAttendance();
    final now = DateTime.now();
    _recent[id] = now;
    HapticFeedback.mediumImpact();
    setState(() => _success = (name: match.student.name, time: now, door: door));
    _successTimer = Timer(const Duration(milliseconds: 3500), () {
      if (mounted) {
        setState(() {
          _success = null;
          _hint = 'Mời bạn tiếp theo';
        });
      }
    });
    Uint8List? photo;
    try {
      photo = await snapshot();
    } catch (_) {/* vẫn ghi điểm danh khi không có ảnh */}
    await students.checkInByFace(match, doorOpened: door, photo: photo);
  }

  @override
  Widget build(BuildContext context) {
    final hasFaces = context.select<StudentProvider, bool>((p) => p.students.any((s) => s.hasFace));
    final s = _success;
    return Scaffold(
      backgroundColor: AppTheme.bgDark,
      extendBodyBehindAppBar: true,
      appBar: AppBar(title: const Text('Điểm danh khuôn mặt')),
      body: Stack(
        fit: StackFit.expand,
        children: [
          FaceCameraView(camera: _camera, color: s != null ? AppTheme.success : Colors.white),
          ListenableBuilder(
            listenable: _camera,
            builder: (context, _) => _camera.isReady
                ? Align(
                    alignment: Alignment.bottomCenter,
                    child: SafeArea(
                      minimum: const EdgeInsets.all(20),
                      child: _panel(s, hasFaces),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _panel(({String name, DateTime time, bool door})? s, bool hasFaces) {
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: s != null ? const Color(0xFF065F46) : AppTheme.bgCard,
          borderRadius: BorderRadius.circular(20),
        ),
        child: s != null
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.check_circle, color: Colors.white, size: 40),
                  const SizedBox(height: 8),
                  Text(s.name,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Text('Đã điểm danh lúc ${formatTime(s.time)}', style: const TextStyle(color: Colors.white, fontSize: 16)),
                  const SizedBox(height: 4),
                  Text(s.door ? 'Cửa đang mở, mời vào lớp' : 'Cửa chưa mở vì mất kết nối với lớp học',
                      textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
                ],
              )
            : Text(
                hasFaces ? _hint : 'Chưa có học sinh nào đăng ký khuôn mặt. Vào mục Học sinh để đăng ký.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w500),
              ),
      ),
    );
  }
}
