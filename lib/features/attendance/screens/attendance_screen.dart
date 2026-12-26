import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/models/attendance_log.dart';
import '../../../core/models/student_model.dart';
import '../../../core/providers/auth_provider.dart';
import '../../../core/providers/device_provider.dart';
import '../../../core/providers/student_provider.dart';
import '../../../core/services/attendance_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/screens/login_screen.dart';
import '../widgets/attendance_ui.dart';
import 'face_checkin_screen.dart';
import 'student_form_screen.dart';

class AttendanceScreen extends StatefulWidget {
  const AttendanceScreen({super.key});

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  CheckInMethod? _filter;

  @override
  Widget build(BuildContext context) {
    final p = context.watch<StudentProvider>();
    final online = context.select<DeviceProvider, bool>((d) => d.isMqttConnected && d.isClassroomDeviceOnline);
    final logs = p.logs.where((l) => _filter == null || l.method == _filter).toList();

    return Scaffold(
      backgroundColor: AppTheme.bgDark,
      appBar: AppBar(
        title: const Text('Điểm danh'),
        actions: [
          if (p.logs.isNotEmpty)
            PopupMenuButton<int>(
              tooltip: 'Thêm',
              color: AppTheme.bgCard,
              onSelected: (_) async {
                final ok = await confirmAction(context,
                    title: 'Xóa lịch sử điểm danh?',
                    body: 'Toàn bộ lịch sử trên điện thoại này sẽ bị xóa. Dữ liệu đã gửi về máy chủ vẫn còn.',
                    action: 'Xóa lịch sử');
                if (ok) await p.clearAttendanceLogs();
              },
              itemBuilder: (_) => const [PopupMenuItem(value: 0, child: Text('Xóa lịch sử', style: TextStyle(color: Colors.white)))],
            ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            sliver: SliverList.list(children: [
              _summary(p),
              const SizedBox(height: 16),
              _faceButton(),
              const SizedBox(height: 10),
              _cardStatus(online),
              if (p.unknownCard != null) ...[const SizedBox(height: 10), _unknownCard(p)],
              if (p.signInRequired) ...[const SizedBox(height: 10), _signIn()],
              const SizedBox(height: 24),
              const Text('Lịch sử', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              Wrap(spacing: 8, children: [
                _chip('Tất cả', null),
                _chip('Khuôn mặt', CheckInMethod.face),
                _chip('Thẻ', CheckInMethod.card),
              ]),
            ]),
          ),
          if (logs.isEmpty)
            const SliverToBoxAdapter(
              child: EmptyState(
                icon: Icons.history,
                title: 'Chưa có lượt điểm danh',
                body: 'Khi học sinh quét khuôn mặt hoặc quẹt thẻ, lượt điểm danh sẽ hiện ở đây.',
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              sliver: SliverList.builder(
                itemCount: logs.length,
                itemBuilder: (_, i) {
                  final newDay = i == 0 || !isSameDay(logs[i].timestamp, logs[i - 1].timestamp);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (newDay)
                        Padding(
                          padding: const EdgeInsets.only(top: 12, bottom: 6),
                          child: Text(formatDay(logs[i].timestamp),
                              style: const TextStyle(color: AppTheme.textSecondary, fontWeight: FontWeight.w600)),
                        ),
                      _logTile(logs[i]),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _summary(StudentProvider p) {
    final total = p.totalCount, present = p.presentCount;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: AppTheme.bgCard, borderRadius: BorderRadius.circular(18)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(TextSpan(
            text: '$present',
            style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.bold),
            children: [
              TextSpan(
                text: ' / $total học sinh có mặt hôm nay',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.normal, color: AppTheme.textSecondary),
              ),
            ],
          )),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: total == 0 ? 0 : present / total,
              minHeight: 8,
              backgroundColor: AppTheme.bgCardLight,
              color: AppTheme.success,
            ),
          ),
        ],
      ),
    );
  }

  Widget _faceButton() => Material(
        color: AppTheme.primary,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const FaceCheckInScreen())),
          child: const Padding(
            padding: EdgeInsets.all(18),
            child: Row(
              children: [
                Icon(Icons.face_retouching_natural, color: Colors.white, size: 36),
                SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Điểm danh bằng khuôn mặt',
                          style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
                      SizedBox(height: 2),
                      Text('Nhìn vào camera để mở cửa', style: TextStyle(color: Colors.white)),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: Colors.white),
              ],
            ),
          ),
        ),
      );

  Widget _cardStatus(bool online) => _notice(
        icon: Icons.contactless,
        color: online ? AppTheme.success : AppTheme.warning,
        title: online ? 'Đầu đọc thẻ đã sẵn sàng' : 'Đầu đọc thẻ đang mất kết nối',
        body: online ? 'Chạm thẻ vào đầu đọc ở cửa lớp để điểm danh.' : 'Kiểm tra nguồn điện và WiFi của thiết bị trong lớp.',
      );

  Widget _unknownCard(StudentProvider p) => _notice(
        icon: Icons.credit_card_off_outlined,
        color: AppTheme.warning,
        title: 'Có thẻ chưa đăng ký',
        body: 'Mã thẻ ${p.unknownCard}',
        actions: [
          TextButton(
            onPressed: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => StudentFormScreen(cardUid: p.unknownCard))),
            child: const Text('Đăng ký thẻ này', style: TextStyle(color: AppTheme.secondary)),
          ),
          TextButton(
            onPressed: p.clearUnknownCard,
            child: const Text('Bỏ qua', style: TextStyle(color: AppTheme.textSecondary)),
          ),
        ],
      );

  Widget _signIn() => _notice(
        icon: Icons.lock_clock_outlined,
        color: AppTheme.warning,
        title: 'Phiên đăng nhập đã hết hạn',
        body: 'Đăng nhập lại để gửi điểm danh về máy chủ.',
        actions: [
          TextButton(
            onPressed: () async {
              await context.read<AuthProvider>().logout();
              if (!mounted) return;
              Navigator.pushAndRemoveUntil(context, MaterialPageRoute(builder: (_) => const LoginScreen()), (_) => false);
            },
            child: const Text('Đăng nhập lại', style: TextStyle(color: AppTheme.secondary)),
          ),
        ],
      );

  Widget _notice({
    required IconData icon,
    required Color color,
    required String title,
    required String body,
    List<Widget> actions = const [],
  }) =>
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: AppTheme.bgCard, borderRadius: BorderRadius.circular(18)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 28),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(body, style: const TextStyle(color: AppTheme.textSecondary)),
                  if (actions.isNotEmpty) Wrap(children: actions),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _chip(String label, CheckInMethod? value) => ChoiceChip(
        label: Text(label),
        selected: _filter == value,
        showCheckmark: false,
        labelStyle: const TextStyle(color: Colors.white),
        backgroundColor: AppTheme.bgCard,
        selectedColor: AppTheme.primary,
        side: BorderSide.none,
        onSelected: (_) => setState(() => _filter = value),
      );

  String _doorText(AttendanceLog l) => switch (l.doorOpened) { true => ', cửa đã mở', false => ', cửa không mở', null => '' };

  Widget _logTile(AttendanceLog l) => Card(
        margin: const EdgeInsets.only(bottom: 8),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: () => _showDetail(l),
          leading: Icon(l.method.icon, color: AppTheme.secondary, size: 28),
          title: Text(l.studentName, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
          subtitle: Text('${l.method.label}${_doorText(l)}', style: const TextStyle(color: AppTheme.textSecondary)),
          trailing: Text(formatTime(l.timestamp), style: const TextStyle(color: Colors.white, fontSize: 16)),
        ),
      );

  void _showDetail(AttendanceLog l) {
    final service = context.read<StudentProvider>().service;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.bgCard,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (l.hasPhoto) ...[_CheckInPhoto(log: l, service: service), const SizedBox(height: 16)],
              Text(l.studentName,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              for (final line in [
                [l.className, l.studentCode].where((x) => x.isNotEmpty).join(', '),
                '${formatDay(l.timestamp)} lúc ${formatTime(l.timestamp)}',
                '${l.method.label}${_doorText(l)}',
                if (!l.synced) 'Đang chờ gửi về máy chủ',
              ])
                if (line.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(line, textAlign: TextAlign.center, style: const TextStyle(color: AppTheme.textSecondary)),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Ảnh lúc điểm danh: lấy từ máy nếu chưa gửi xong, ngược lại tải từ máy chủ.
class _CheckInPhoto extends StatefulWidget {
  final AttendanceLog log;
  final AttendanceService service;
  const _CheckInPhoto({required this.log, required this.service});

  @override
  State<_CheckInPhoto> createState() => _CheckInPhotoState();
}

class _CheckInPhotoState extends State<_CheckInPhoto> {
  late final Future<(File?, Map<String, String>?)> _source = () async {
    final file = await widget.service.pendingPhoto(widget.log.id);
    return (file, file == null ? await widget.service.authHeaders() : null);
  }();

  Widget _fallback(BuildContext _, Object _, StackTrace? _) => const Center(
      child: Text('Chưa tải được ảnh', style: TextStyle(color: AppTheme.textSecondary)));

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Container(
          height: 280,
          width: double.infinity,
          color: AppTheme.bgCardLight,
          child: FutureBuilder(
            future: _source,
            builder: (context, snap) {
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final (file, headers) = snap.data!;
              return file != null
                  ? Image.file(file, fit: BoxFit.contain, errorBuilder: _fallback)
                  : Image.network(widget.service.photoUrl(widget.log),
                      headers: headers, fit: BoxFit.contain, errorBuilder: _fallback);
            },
          ),
        ),
      );
}
