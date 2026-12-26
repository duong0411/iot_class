import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/models/student_model.dart';
import '../../../core/providers/student_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../widgets/attendance_ui.dart';
import 'student_form_screen.dart';

class StudentsScreen extends StatefulWidget {
  const StudentsScreen({super.key});

  @override
  State<StudentsScreen> createState() => _StudentsScreenState();
}

class _StudentsScreenState extends State<StudentsScreen> {
  String _query = '';

  void _open([StudentModel? s]) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => StudentFormScreen(student: s)));

  @override
  Widget build(BuildContext context) {
    final all = context.watch<StudentProvider>().students;
    final q = _query.trim().toLowerCase();
    final list = all
        .where((s) => '${s.name} ${s.studentCode} ${s.className}'.toLowerCase().contains(q))
        .toList()
      ..sort((a, b) => a.name.split(' ').last.compareTo(b.name.split(' ').last));

    return Scaffold(
      backgroundColor: AppTheme.bgDark,
      appBar: AppBar(title: Text(all.isEmpty ? 'Học sinh' : 'Học sinh (${all.length})')),
      floatingActionButton: all.isEmpty
          ? null
          : FloatingActionButton.extended(
              heroTag: 'add-student',
              backgroundColor: AppTheme.primary,
              foregroundColor: Colors.white,
              onPressed: _open,
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('Thêm học sinh'),
            ),
      body: all.isEmpty
          ? Center(
              child: EmptyState(
                icon: Icons.groups_outlined,
                title: 'Chưa có học sinh',
                body: 'Thêm học sinh rồi đăng ký thẻ hoặc khuôn mặt để bắt đầu điểm danh.',
                action: ElevatedButton(onPressed: _open, child: const Text('Thêm học sinh')),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                TextField(
                  onChanged: (v) => setState(() => _query = v),
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(hintText: 'Tìm theo tên, lớp hoặc mã', prefixIcon: Icon(Icons.search)),
                ),
                const SizedBox(height: 12),
                if (list.isEmpty)
                  const EmptyState(icon: Icons.search_off, title: 'Không tìm thấy', body: 'Thử tìm bằng tên hoặc mã khác.'),
                for (final s in list) _tile(s),
              ],
            ),
    );
  }

  Widget _tile(StudentModel s) {
    final info = [s.className, s.studentCode].where((x) => x.isNotEmpty).join(', ');
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: () => _open(s),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: StudentAvatar(s.initials, present: s.isPresent),
        title: Text(s.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (info.isNotEmpty) Text(info, style: const TextStyle(color: AppTheme.textSecondary)),
            Text(
              s.isPresent ? 'Có mặt lúc ${formatTime(s.lastCheckIn!)}' : 'Chưa điểm danh hôm nay',
              style: TextStyle(color: s.isPresent ? AppTheme.success : AppTheme.textMuted),
            ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _badge(Icons.contactless, s.hasCard, 'thẻ'),
            const SizedBox(width: 10),
            _badge(Icons.face_retouching_natural, s.hasFace, 'khuôn mặt'),
          ],
        ),
      ),
    );
  }

  Widget _badge(IconData icon, bool on, String what) => Tooltip(
        message: on ? 'Đã đăng ký $what' : 'Chưa đăng ký $what',
        child: Icon(icon, size: 24, color: on ? AppTheme.secondary : const Color(0xFF475569)),
      );
}
