import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import '../../../core/face/face_camera.dart';
import '../../../core/models/attendance_log.dart';
import '../../../core/models/student_model.dart';
import '../../../core/theme/app_theme.dart';

String _two(int n) => n.toString().padLeft(2, '0');
String formatTime(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';
String formatDay(DateTime t) {
  final now = DateTime.now();
  if (isSameDay(t, now)) return 'Hôm nay';
  if (isSameDay(t, DateTime(now.year, now.month, now.day - 1))) return 'Hôm qua';
  return '${_two(t.day)}/${_two(t.month)}/${t.year}';
}

extension CheckInMethodUi on CheckInMethod {
  String get label => this == CheckInMethod.face ? 'Khuôn mặt' : 'Thẻ';
  IconData get icon => this == CheckInMethod.face ? Icons.face_retouching_natural : Icons.contactless;
}

void showMessage(BuildContext context, String text, {bool error = false, SnackBarAction? action}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(text, style: const TextStyle(color: Colors.white)),
      behavior: SnackBarBehavior.floating,
      backgroundColor: error ? const Color(0xFFB91C1C) : const Color(0xFF334155),
      persist: false,
      action: action,
    ));
}

Future<bool> confirmAction(BuildContext context, {required String title, required String body, required String action}) async {
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppTheme.bgCard,
          title: Text(title, style: const TextStyle(fontSize: 18)),
          content: Text(body, style: const TextStyle(color: AppTheme.textSecondary)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Giữ lại', style: TextStyle(color: AppTheme.textSecondary)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action, style: const TextStyle(color: Color(0xFFFCA5A5), fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ) ??
      false;
}

class StudentAvatar extends StatelessWidget {
  final String initials;
  final bool present;
  const StudentAvatar(this.initials, {super.key, this.present = false});

  @override
  Widget build(BuildContext context) => CircleAvatar(
        radius: 22,
        backgroundColor: present ? const Color(0xFF065F46) : AppTheme.bgCardLight,
        child: Text(initials, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
      );
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final Widget? action;
  const EmptyState({super.key, required this.icon, required this.title, required this.body, this.action});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: AppTheme.textMuted),
            const SizedBox(height: 12),
            Text(title,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(body, textAlign: TextAlign.center, style: const TextStyle(color: AppTheme.textSecondary, height: 1.4)),
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      );
}

/// Camera toàn màn hình với khung bầu dục; [color] đổi theo trạng thái nhận diện.
class FaceCameraView extends StatelessWidget {
  final FaceCamera camera;
  final Color color;
  final double progress;
  const FaceCameraView({super.key, required this.camera, required this.color, this.progress = 0});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: camera,
      builder: (context, _) {
        final c = camera.controller;
        if (camera.error != null) {
          return ColoredBox(
            color: AppTheme.bgDark,
            child: Center(
              child: EmptyState(
                icon: Icons.no_photography_outlined,
                title: 'Chưa dùng được camera',
                body: camera.error!,
                action: FilledButton(onPressed: camera.start, child: const Text('Thử lại')),
              ),
            ),
          );
        }
        if (c == null || !camera.isReady) {
          return const ColoredBox(
            color: AppTheme.bgDark,
            child: Center(child: CircularProgressIndicator(color: AppTheme.secondary)),
          );
        }
        final size = c.value.previewSize!;
        return Stack(
          fit: StackFit.expand,
          children: [
            ClipRect(
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(width: size.shortestSide, height: size.longestSide, child: CameraPreview(c)),
              ),
            ),
            CustomPaint(painter: _OvalPainter(color, progress)),
          ],
        );
      },
    );
  }
}

class _OvalPainter extends CustomPainter {
  final Color color;
  final double progress;
  const _OvalPainter(this.color, this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    final w = (size.width * 0.72).clamp(0.0, size.height * 0.42);
    final oval = Rect.fromCenter(center: Offset(size.width / 2, size.height * 0.42), width: w, height: w * 1.3);
    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), Path()..addOval(oval)),
      Paint()..color = const Color(0xB30F172A),
    );
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 5;
    canvas.drawOval(oval, line..color = progress > 0 ? Colors.white24 : color);
    if (progress > 0) canvas.drawArc(oval, -1.5708, 6.2832 * progress, false, line..color = color);
  }

  @override
  bool shouldRepaint(_OvalPainter old) => old.color != color || old.progress != progress;
}
