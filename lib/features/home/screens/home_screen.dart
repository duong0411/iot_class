import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/providers/device_provider.dart';
import '../../../core/providers/student_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../attendance/screens/attendance_screen.dart';
import '../../attendance/screens/student_form_screen.dart';
import '../../attendance/screens/students_screen.dart';
import '../../attendance/widgets/attendance_ui.dart';
import 'classroom_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;
  StudentProvider? _students;
  DeviceProvider? _device;
  StreamSubscription<CardScan>? _scans;

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => context.read<StudentProvider>().syncLogs());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final students = _students = context.read<StudentProvider>()..active = true;
      _device = context.read<DeviceProvider>()..attachStudentProvider(students);
      _scans = students.cardScans.listen(_onCard);
      students.syncLogs();
    });
  }

  @override
  void dispose() {
    // Đăng xuất: ngừng ghi nhận thẻ và đồng bộ trên máy này.
    _students?.active = false;
    _device?.studentProvider = null;
    _lifecycle.dispose();
    _scans?.cancel();
    super.dispose();
  }

  void _onCard(CardScan scan) {
    // Màn hình khác đang mở (ví dụ đang đăng ký thẻ) tự xử lý.
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final s = scan.student;
    if (s == null) {
      showMessage(context, 'Có thẻ chưa đăng ký',
          action: SnackBarAction(
            label: 'Đăng ký',
            textColor: AppTheme.secondary,
            onPressed: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => StudentFormScreen(cardUid: scan.uid))),
          ));
    } else {
      showMessage(context, '${s.name} đã điểm danh bằng thẻ');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bgDark,
      body: IndexedStack(
        index: _index,
        children: [
          ClassroomScreen(onOpenAttendance: () => setState(() => _index = 1)),
          const AttendanceScreen(),
          const StudentsScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBarTheme(
        data: NavigationBarThemeData(
          backgroundColor: AppTheme.bgCard,
          indicatorColor: AppTheme.primary,
          iconTheme: const WidgetStatePropertyAll(IconThemeData(color: Colors.white)),
          labelTextStyle: const WidgetStatePropertyAll(TextStyle(color: Colors.white, fontSize: 13)),
        ),
        child: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (i) => setState(() => _index = i),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.school_outlined), selectedIcon: Icon(Icons.school), label: 'Lớp học'),
            NavigationDestination(icon: Icon(Icons.how_to_reg_outlined), selectedIcon: Icon(Icons.how_to_reg), label: 'Điểm danh'),
            NavigationDestination(icon: Icon(Icons.groups_outlined), selectedIcon: Icon(Icons.groups), label: 'Học sinh'),
          ],
        ),
      ),
    );
  }
}
