import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/models/attendance_log.dart';
import '../../../core/providers/device_provider.dart';
import '../../../core/providers/student_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/sign_out.dart';
import '../widgets/attendance_ui.dart';
import '../widgets/history.dart';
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
          PopupMenuButton<int>(
            tooltip: 'Thêm',
            color: AppTheme.bgCard,
            onSelected: (v) async {
              if (v == 1) return signOut(context);
              final ok = await confirmAction(context,
                  title: 'Xóa lịch sử điểm danh?',
                  body: 'Toàn bộ lịch sử trên điện thoại này sẽ bị xóa. Các điện thoại khác và máy chủ vẫn còn.',
                  action: 'Xóa lịch sử');
              if (ok) await p.clearAttendanceLogs();
            },
            itemBuilder: (_) => [
              if (p.logs.isNotEmpty)
                const PopupMenuItem(value: 0, child: Text('Xóa lịch sử', style: TextStyle(color: Colors.white))),
              const PopupMenuItem(value: 1, child: Text('Đăng xuất', style: TextStyle(color: Colors.white))),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: p.syncLogs,
        child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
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
            HistorySliver(logs: logs, service: p.service),
        ],
      ),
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
        body: 'Đăng nhập lại để đồng bộ lịch sử điểm danh.',
        actions: [
          TextButton(
            onPressed: () => signOut(context, ask: false),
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
}
