import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/providers/auth_provider.dart';
import '../attendance/widgets/attendance_ui.dart';
import 'screens/login_screen.dart';

Future<void> signOut(BuildContext context, {bool ask = true}) async {
  if (ask) {
    final ok = await confirmAction(context,
        title: 'Đăng xuất?', body: 'Bạn cần đăng nhập lại để xem điểm danh.', action: 'Đăng xuất');
    if (!ok || !context.mounted) return;
  }
  await context.read<AuthProvider>().logout();
  if (!context.mounted) return;
  Navigator.pushAndRemoveUntil(context, MaterialPageRoute(builder: (_) => const LoginScreen()), (_) => false);
}
