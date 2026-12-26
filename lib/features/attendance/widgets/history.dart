import 'dart:io';
import 'package:flutter/material.dart';
import '../../../core/models/attendance_log.dart';
import '../../../core/models/student_model.dart';
import '../../../core/services/attendance_service.dart';
import '../../../core/theme/app_theme.dart';
import 'attendance_ui.dart';

/// Danh sách lượt điểm danh, nhóm theo ngày. Chạm vào một lượt để xem chi tiết và ảnh.
class HistorySliver extends StatelessWidget {
  final List<AttendanceLog> logs;
  final AttendanceService service;
  const HistorySliver({super.key, required this.logs, required this.service});

  @override
  Widget build(BuildContext context) => SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        sliver: SliverList.builder(
          itemCount: logs.length,
          itemBuilder: (_, i) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (i == 0 || !isSameDay(logs[i].timestamp, logs[i - 1].timestamp))
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 6),
                  child: Text(formatDay(logs[i].timestamp),
                      style: const TextStyle(color: AppTheme.textSecondary, fontWeight: FontWeight.w600)),
                ),
              _tile(context, logs[i]),
            ],
          ),
        ),
      );

  static String _doorText(AttendanceLog l) =>
      switch (l.doorOpened) { true => ', cửa đã mở', false => ', cửa không mở', null => '' };

  Widget _tile(BuildContext context, AttendanceLog l) => Card(
        margin: const EdgeInsets.only(bottom: 8),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: () => _showDetail(context, l),
          leading: Icon(l.method.icon, color: AppTheme.secondary, size: 28),
          title: Text(l.studentName, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
          subtitle: Text('${l.method.label}${_doorText(l)}', style: const TextStyle(color: AppTheme.textSecondary)),
          trailing: Text(formatTime(l.timestamp), style: const TextStyle(color: Colors.white, fontSize: 16)),
        ),
      );

  void _showDetail(BuildContext context, AttendanceLog l) {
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
