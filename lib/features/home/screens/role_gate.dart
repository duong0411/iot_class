import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/services/attendance_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../attendance/widgets/attendance_ui.dart';
import '../../auth/sign_out.dart';
import 'home_screen.dart';
import 'parent_home_screen.dart';

/// Chọn màn hình theo vai trò do máy chủ trả về. Vai trò được nhớ để mở app khi mất mạng.
class RoleGate extends StatefulWidget {
  final AttendanceService? service;
  final Widget admin;
  const RoleGate({super.key, this.service, this.admin = const HomeScreen()});

  @override
  State<RoleGate> createState() => _RoleGateState();
}

class _RoleGateState extends State<RoleGate> {
  late final _service = widget.service ?? AttendanceService();
  bool? _isAdmin;
  UploadResult? _problem;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_problem != null) setState(() => _problem = null);
    final prefs = await SharedPreferences.getInstance();
    final key = 'is_admin_${await _service.accountId()}';
    if (mounted && prefs.containsKey(key)) setState(() => _isAdmin = prefs.getBool(key));
    final (result, account) = await _service.fetchAccount();
    if (account != null) await prefs.setBool(key, account.isAdmin);
    if (!mounted) return;
    setState(() {
      if (account != null) {
        _isAdmin = account.isAdmin;
      } else {
        _problem = result;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_isAdmin == true) return widget.admin;
    if (_isAdmin == false) return ParentHomeScreen(service: _service);
    final expired = _problem == UploadResult.signInRequired;
    return Scaffold(
      backgroundColor: AppTheme.bgDark,
      body: Center(
        child: _problem == null
            ? const CircularProgressIndicator(color: AppTheme.secondary)
            : EmptyState(
                icon: expired ? Icons.lock_clock_outlined : Icons.wifi_off,
                title: expired ? 'Phiên đăng nhập đã hết hạn' : 'Chưa kết nối được máy chủ',
                body: expired ? 'Hãy đăng nhập lại để tiếp tục.' : 'Kiểm tra mạng rồi thử lại.',
                action: FilledButton(
                  onPressed: expired ? () => signOut(context, ask: false) : _load,
                  child: Text(expired ? 'Đăng nhập lại' : 'Thử lại'),
                ),
              ),
      ),
    );
  }
}
