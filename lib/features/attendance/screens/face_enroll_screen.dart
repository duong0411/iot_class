import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../../core/face/face_camera.dart';
import '../../../core/face/face_engine.dart';
import '../../../core/providers/student_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../widgets/attendance_ui.dart';

/// Lấy đúng một ảnh nhìn thẳng, đủ rõ. Trả về đặc trưng khuôn mặt của ảnh đó.
class FaceEnrollScreen extends StatefulWidget {
  final String name;
  final String? studentId;

  /// Chỉ thay trong test.
  final FaceCamera Function(FaceResultHandler onResult)? cameraBuilder;
  const FaceEnrollScreen({super.key, required this.name, this.studentId, this.cameraBuilder});

  @override
  State<FaceEnrollScreen> createState() => _FaceEnrollScreenState();
}

class _FaceEnrollScreenState extends State<FaceEnrollScreen> {
  late final FaceCamera _camera = widget.cameraBuilder?.call(_onResult) ?? FaceCamera(onResult: _onResult);
  String? _problem;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(_camera);
    _camera.start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(_camera);
    _camera.dispose();
    super.dispose();
  }

  Future<void> _onResult(FaceResult r, Future<Uint8List> Function() _) async {
    if (!mounted || _done) return;
    final problem = _check(r);
    if (problem != _problem) setState(() => _problem = problem);
    if (problem != null) return;

    final e = r.embedding!;
    _done = true;
    final other = context.read<StudentProvider>().matchFace(e, ignoreId: widget.studentId);
    if (other != null) {
      showMessage(context, 'Khuôn mặt này đã đăng ký cho ${other.student.name}', error: true);
      Navigator.pop(context);
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {});
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (mounted) Navigator.pop(context, e);
  }

  String? _check(FaceResult r) {
    if (r.faceCount == 0 || r.embedding == null) return 'Đưa khuôn mặt vào khung';
    if (r.faceCount > 1) return 'Chỉ để một người trong khung';
    if (r.w < 0.28) return 'Tiến lại gần hơn';
    if (r.brightness < 50) return 'Hơi tối, hãy ra chỗ sáng hơn';
    if (r.brightness > 225) return 'Quá chói, hãy tránh đèn chiếu vào mặt';
    if (r.sharpness < 15) return 'Hình bị mờ, hãy giữ yên';
    if (r.roll.abs() > 20) return 'Giữ thẳng đầu';
    if (r.yaw.abs() > 0.2) return 'Nhìn thẳng vào camera';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bgDark,
      extendBodyBehindAppBar: true,
      appBar: AppBar(title: const Text('Đăng ký khuôn mặt')),
      body: Stack(
        fit: StackFit.expand,
        children: [
          FaceCameraView(camera: _camera, color: _done ? AppTheme.success : Colors.white, progress: _done ? 1 : 0),
          ListenableBuilder(
            listenable: _camera,
            builder: (context, _) => !_camera.isReady
                ? const SizedBox.shrink()
                : Align(
                    alignment: Alignment.bottomCenter,
                    child: SafeArea(
                      minimum: const EdgeInsets.all(20),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(color: AppTheme.bgCard, borderRadius: BorderRadius.circular(20)),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(widget.name, style: const TextStyle(color: AppTheme.textSecondary)),
                            const SizedBox(height: 6),
                            Text(
                              _done ? 'Đã chụp xong' : _problem ?? 'Nhìn thẳng vào camera',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
