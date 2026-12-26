import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../../core/models/student_model.dart';
import '../../../core/providers/device_provider.dart';
import '../../../core/providers/student_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../widgets/attendance_ui.dart';
import 'face_enroll_screen.dart';

/// Thêm hoặc sửa học sinh: tên, lớp, thẻ và khuôn mặt.
class StudentFormScreen extends StatefulWidget {
  final StudentModel? student;
  final String? cardUid;
  const StudentFormScreen({super.key, this.student, this.cardUid});

  @override
  State<StudentFormScreen> createState() => _StudentFormScreenState();
}

class _StudentFormScreenState extends State<StudentFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.student?.name);
  late final _class = TextEditingController(text: widget.student?.className);
  late final _code = TextEditingController(text: widget.student?.studentCode);
  late final _parents = TextEditingController(text: widget.student?.parentEmails.join(', '));
  late String _card = widget.cardUid ?? widget.student?.rfidUid ?? '';
  late List<Float32List> _faces = widget.student?.faces ?? const [];
  StreamSubscription<CardScan>? _scan;
  bool _saving = false;

  @override
  void dispose() {
    _scan?.cancel();
    _name.dispose();
    _class.dispose();
    _code.dispose();
    _parents.dispose();
    super.dispose();
  }

  static List<String> _emails(String v) =>
      {for (final e in v.toLowerCase().split(RegExp(r'[\s,;]+'))) if (e.isNotEmpty) e}.toList();

  void _waitForCard() {
    if (!context.read<DeviceProvider>().isClassroomDeviceOnline) {
      showMessage(context, 'Đầu đọc thẻ đang mất kết nối. Hãy kiểm tra thiết bị trong lớp.', error: true);
      return;
    }
    setState(() => _scan = context.read<StudentProvider>().cardScans.listen((scan) {
          final owner = scan.student;
          if (owner != null && owner.id != widget.student?.id) {
            showMessage(context, 'Thẻ này đã đăng ký cho ${owner.name}. Hãy dùng thẻ khác.', error: true);
            return;
          }
          HapticFeedback.mediumImpact();
          _stopWaiting(card: scan.uid);
        }));
  }

  void _stopWaiting({String? card}) {
    _scan?.cancel();
    setState(() {
      _scan = null;
      if (card != null) _card = card;
    });
  }

  Future<void> _scanFace() async {
    final name = _name.text.trim();
    final face = await Navigator.push<Float32List>(
      context,
      MaterialPageRoute(builder: (_) => FaceEnrollScreen(name: name.isEmpty ? 'Học sinh mới' : name, studentId: widget.student?.id)),
    );
    if (face != null && mounted) setState(() => _faces = [face]);
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final error = await context.read<StudentProvider>().saveStudent(
          id: widget.student?.id,
          name: _name.text,
          className: _class.text,
          studentCode: _code.text,
          rfidUid: _card,
          faces: _faces,
          parentEmails: _emails(_parents.text),
        );
    if (!mounted) return;
    setState(() => _saving = false);
    showMessage(context, error ?? 'Đã lưu ${_name.text.trim()}', error: error != null);
    if (error == null) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final s = widget.student!;
    final ok = await confirmAction(context,
        title: 'Xóa ${s.name}?',
        body: 'Thẻ và khuôn mặt của học sinh này sẽ không dùng để điểm danh được nữa. Lịch sử điểm danh vẫn được giữ.',
        action: 'Xóa học sinh');
    if (!ok || !mounted) return;
    await context.read<StudentProvider>().deleteStudent(s.id);
    if (!mounted) return;
    showMessage(context, 'Đã xóa ${s.name}');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _scan != null;
    return Scaffold(
      backgroundColor: AppTheme.bgDark,
      appBar: AppBar(
        title: Text(widget.student == null ? 'Thêm học sinh' : 'Sửa thông tin'),
        actions: [
          if (widget.student != null)
            IconButton(tooltip: 'Xóa học sinh', onPressed: _delete, icon: const Icon(Icons.delete_outline)),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(labelText: 'Họ và tên'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Vui lòng nhập họ và tên' : null,
            ),
            const SizedBox(height: 20),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _class,
                    textInputAction: TextInputAction.next,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(labelText: 'Lớp'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _code,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(labelText: 'Mã học sinh'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            TextFormField(
              controller: _parents,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                labelText: 'Email phụ huynh',
                helperText: 'Tài khoản dùng email này sẽ xem được lịch sử của học sinh. Nhiều email thì cách nhau bằng dấu phẩy.',
                helperMaxLines: 3,
                helperStyle: TextStyle(color: AppTheme.textMuted),
              ),
              validator: (v) {
                final list = _emails(v ?? '');
                if (list.length > 6) return 'Tối đa 6 email';
                return list.every((e) => RegExp(r'^[^@]+@[^@]+\.[^@]+$').hasMatch(e)) ? null : 'Email chưa đúng';
              },
            ),
            const SizedBox(height: 24),
            const Text('Cách điểm danh', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            const Text('Đăng ký một hoặc cả hai cách.', style: TextStyle(color: AppTheme.textSecondary)),
            const SizedBox(height: 12),
            _method(
              icon: Icons.contactless,
              title: 'Thẻ',
              status: waiting
                  ? 'Hãy chạm thẻ vào đầu đọc ở cửa lớp'
                  : _card.isEmpty
                      ? 'Chưa đăng ký'
                      : 'Đã đăng ký, mã $_card',
              active: _card.isNotEmpty && !waiting,
              busy: waiting,
              button: waiting ? 'Dừng' : (_card.isEmpty ? 'Đăng ký thẻ' : 'Đổi thẻ'),
              onPressed: waiting ? _stopWaiting : _waitForCard,
              onRemove: _card.isEmpty || waiting ? null : () => setState(() => _card = ''),
            ),
            const SizedBox(height: 12),
            _method(
              icon: Icons.face_retouching_natural,
              title: 'Khuôn mặt',
              status: _faces.isEmpty ? 'Chưa đăng ký' : 'Đã đăng ký',
              active: _faces.isNotEmpty,
              button: _faces.isEmpty ? 'Quét khuôn mặt' : 'Quét lại',
              onPressed: _scanFace,
              onRemove: _faces.isEmpty ? null : () => setState(() => _faces = const []),
            ),
            const SizedBox(height: 12),
            const Text(
              'Lúc đăng ký, ứng dụng chỉ lưu đặc điểm khuôn mặt trên điện thoại này, không lưu ảnh. '
              'Mỗi lần điểm danh bằng khuôn mặt, một ảnh chụp được gửi về máy chủ để đối chiếu.',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 13, height: 1.4),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: ElevatedButton(onPressed: _saving ? null : _save, child: const Text('Lưu học sinh')),
      ),
    );
  }

  Widget _method({
    required IconData icon,
    required String title,
    required String status,
    required bool active,
    required String button,
    required VoidCallback onPressed,
    VoidCallback? onRemove,
    bool busy = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppTheme.bgCard, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: active ? AppTheme.success : AppTheme.textMuted, size: 30),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(status, style: TextStyle(color: active ? AppTheme.success : AppTheme.textSecondary)),
                  ],
                ),
              ),
              if (busy) const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              FilledButton.tonal(
                style: FilledButton.styleFrom(backgroundColor: AppTheme.bgCardLight, foregroundColor: Colors.white),
                onPressed: onPressed,
                child: Text(button),
              ),
              if (onRemove != null)
                TextButton(
                  onPressed: onRemove,
                  child: const Text('Gỡ', style: TextStyle(color: AppTheme.textSecondary)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
