import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/models/attendance_log.dart';
import '../../../core/models/student_model.dart';
import '../../../core/services/attendance_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../attendance/widgets/attendance_ui.dart';
import '../../attendance/widgets/history.dart';
import '../../auth/sign_out.dart';

/// Màn hình của phụ huynh: chỉ có các con được liên kết. Dữ liệu lấy từ máy chủ, không lưu trên máy.
class ParentHomeScreen extends StatefulWidget {
  final AttendanceService service;
  const ParentHomeScreen({super.key, required this.service});

  @override
  State<ParentHomeScreen> createState() => _ParentHomeScreenState();
}

class _ParentHomeScreenState extends State<ParentHomeScreen> {
  List<StudentModel>? _children;
  List<AttendanceLog> _logs = const [];
  String? _selected;
  UploadResult? _problem;
  bool _loading = false;
  Timer? _timer;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _refresh());
    _refresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_loading) return;
    _loading = true;
    try {
      final (accountResult, account) = await widget.service.fetchAccount();
      final (logResult, logs) = await widget.service.fetch(DateTime.now().subtract(const Duration(days: 30)));
      if (!mounted) return;
      setState(() {
        _problem = account == null
            ? accountResult
            : logResult == UploadResult.done
                ? null
                : logResult;
        if (account != null) {
          _children = account.children;
          if (!account.children.any((c) => c.id == _selected)) _selected = null;
        }
        if (logResult == UploadResult.done) _logs = logs;
      });
    } finally {
      _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final children = _children;
    final logs = [for (final l in _logs) if (_selected == null || l.studentId == _selected) l];
    return Scaffold(
      backgroundColor: AppTheme.bgDark,
      appBar: AppBar(
        title: const Text('Điểm danh của con'),
        actions: [IconButton(tooltip: 'Đăng xuất', onPressed: () => signOut(context), icon: const Icon(Icons.logout))],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              sliver: SliverList.list(children: [
                if (_problem != null) _notice(),
                if (children == null && _problem == null)
                  const Padding(
                    padding: EdgeInsets.all(48),
                    child: Center(child: CircularProgressIndicator(color: AppTheme.secondary)),
                  ),
                if (children != null && children.isEmpty)
                  const EmptyState(
                    icon: Icons.family_restroom,
                    title: 'Chưa liên kết với học sinh',
                    body: 'Hãy gửi email bạn dùng để đăng nhập cho giáo viên. '
                        'Sau khi giáo viên thêm email này, lịch sử điểm danh của con sẽ hiện ở đây.',
                  ),
                for (final c in children ?? const <StudentModel>[]) _childCard(c),
                if (children != null && children.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('Lịch sử 30 ngày', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)),
                  if (children.length > 1) ...[
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, children: [_chip('Tất cả', null), for (final c in children) _chip(c.name, c.id)]),
                  ],
                  if (logs.isEmpty)
                    const EmptyState(
                      icon: Icons.history,
                      title: 'Chưa có lượt điểm danh',
                      body: 'Khi con quẹt thẻ hoặc quét khuôn mặt ở lớp, lượt điểm danh sẽ hiện ở đây.',
                    ),
                ],
              ]),
            ),
            if (children != null && children.isNotEmpty) HistorySliver(logs: logs, service: widget.service),
          ],
        ),
      ),
    );
  }

  Widget _childCard(StudentModel c) {
    final today = _logs.where((l) => l.studentId == c.id && isSameDay(l.timestamp, DateTime.now()));
    final info = [c.className, c.studentCode].where((x) => x.isNotEmpty).join(', ');
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: StudentAvatar(c.initials, present: today.isNotEmpty),
        title: Text(c.name, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (info.isNotEmpty) Text(info, style: const TextStyle(color: AppTheme.textSecondary)),
            Text(
              // Danh sách mới nhất trước nên phần tử cuối là lượt đầu tiên trong ngày.
              today.isEmpty ? 'Chưa điểm danh hôm nay' : 'Đến lớp lúc ${formatTime(today.last.timestamp)}',
              style: TextStyle(color: today.isEmpty ? AppTheme.textMuted : AppTheme.success),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, String? id) => ChoiceChip(
        label: Text(label),
        selected: _selected == id,
        showCheckmark: false,
        labelStyle: const TextStyle(color: Colors.white),
        backgroundColor: AppTheme.bgCard,
        selectedColor: AppTheme.primary,
        side: BorderSide.none,
        onSelected: (_) => setState(() => _selected = id),
      );

  Widget _notice() {
    final expired = _problem == UploadResult.signInRequired;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        leading: Icon(expired ? Icons.lock_clock_outlined : Icons.wifi_off, color: AppTheme.warning),
        title: Text(expired ? 'Phiên đăng nhập đã hết hạn' : 'Chưa cập nhật được lịch sử',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
        subtitle: Text(expired ? 'Hãy đăng nhập lại để xem tiếp.' : 'Kiểm tra mạng, ứng dụng sẽ tự thử lại.',
            style: const TextStyle(color: AppTheme.textSecondary)),
        trailing: expired
            ? TextButton(
                onPressed: () => signOut(context, ask: false),
                child: const Text('Đăng nhập', style: TextStyle(color: AppTheme.secondary)))
            : null,
      ),
    );
  }
}
