import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/providers/device_provider.dart';
import '../../../core/providers/student_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../widgets/schedule_management_dialog.dart';

class ClassroomScreen extends StatelessWidget {
  final VoidCallback? onOpenAttendance;
  const ClassroomScreen({super.key, this.onOpenAttendance});

  @override
  Widget build(BuildContext context) {
    final device = Provider.of<DeviceProvider>(context);
    final students = Provider.of<StudentProvider>(context);
    final online = device.isMqttConnected && device.isClassroomDeviceOnline;
    final noData = device.lastClassroomDataTime == null;
    final alarm = device.classroomGas || device.classroomFire;

    return Scaffold(
      backgroundColor: AppTheme.bgDark,
      appBar: AppBar(
        backgroundColor: AppTheme.bgCard,
        elevation: 0,
        title: const Text('Lớp học thông minh', style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            tooltip: 'Lịch phát thông báo',
            onPressed: () => showDialog(context: context, builder: (_) => const ScheduleManagementDialog()),
            icon: const Icon(Icons.alarm_on, color: Colors.cyanAccent),
          ),
          _onlineChip(device.isMqttConnected && device.isClassroomDeviceOnline),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          device.requestClassroomStatus();
          await Future.delayed(const Duration(milliseconds: 500));
        },
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (!device.isClassroomDeviceOnline) _banner(
              color: Colors.redAccent,
              icon: Icons.wifi_off,
              title: 'Chưa kết nối được với lớp học',
              body: 'Kiểm tra nguồn điện và WiFi của thiết bị trong lớp. Số liệu bên dưới có thể đã cũ.',
            ),
            if (alarm) _banner(
              color: device.classroomFire ? Colors.deepOrange : Colors.amber,
              icon: device.classroomFire ? Icons.local_fire_department : Icons.cloud,
              title: device.classroomFire && device.classroomGas
                  ? 'Cảnh báo cháy và CO2'
                  : device.classroomFire
                      ? 'Cảnh báo cháy'
                      : 'Cảnh báo CO2',
              body: 'Còi báo động trong lớp đang kêu. Hãy kiểm tra lớp học ngay.',
            ),
            _summary(students, onOpenAttendance),
            const SizedBox(height: 16),
            const _SectionTitle('Môi trường'),
            Row(
              children: [
                _sensor('Nhiệt độ', noData ? '--' : '${device.classroomTemp.toStringAsFixed(1)}°C', Icons.thermostat, Colors.orangeAccent),
                const SizedBox(width: 10),
                _sensor('Độ ẩm', noData ? '--' : '${device.classroomHumi.toStringAsFixed(0)}%', Icons.water_drop, Colors.lightBlueAccent),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                _sensor(
                  'Ánh sáng',
                  noData ? '--' : device.classroomLightStatus,
                  device.classroomLightDark ? Icons.nightlight : Icons.wb_sunny,
                  device.classroomLightDark ? Colors.blueGrey : Colors.amber,
                ),
                const SizedBox(width: 10),
                _sensor(
                  'Thân nhiệt',
                  device.classroomBody == null ? '--' : '${device.classroomBody!.toStringAsFixed(1)}°C',
                  Icons.personal_injury,
                  Colors.pinkAccent,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                _sensor('CO2', device.classroomGas ? 'Cảnh báo' : (online ? 'An toàn' : 'Chưa rõ'), Icons.cloud, device.classroomGas ? Colors.redAccent : (online ? Colors.greenAccent : Colors.blueGrey)),
                const SizedBox(width: 10),
                _sensor('Cháy', device.classroomFire ? 'Cảnh báo' : (online ? 'An toàn' : 'Chưa rõ'), Icons.local_fire_department, device.classroomFire ? Colors.deepOrange : (online ? Colors.greenAccent : Colors.blueGrey)),
              ],
            ),
            const SizedBox(height: 18),
            _actuatorCard(
              icon: Icons.lightbulb,
              color: Colors.amberAccent,
              title: 'Đèn',
              auto: device.isLedAuto,
              isOn: device.classroomLedState,
              rule: 'Tự động bật khi trời tối, tắt khi đủ sáng.',
              onMode: (auto) => device.setClassroomLedMode(auto),
              onPower: device.toggleClassroomLed,
            ),
            const SizedBox(height: 12),
            _actuatorCard(
              icon: Icons.air,
              color: Colors.cyanAccent,
              title: 'Quạt',
              auto: device.isFanAuto,
              isOn: device.classroomFanState,
              rule: 'Tự động bật khi nóng trên 30°C hoặc có khí CO2.',
              onMode: (auto) => device.setClassroomFanMode(auto),
              onPower: device.toggleClassroomFan,
            ),
            const SizedBox(height: 12),
            _doorCard(device),
            const SizedBox(height: 12),
            _scheduleTile(context),
          ],
        ),
      ),
    );
  }

  Widget _onlineChip(bool online) {
    final color = online ? Colors.greenAccent : Colors.redAccent;
    return Container(
      margin: const EdgeInsets.only(right: 12),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color),
      ),
      child: Text(online ? 'Đã kết nối' : 'Mất kết nối', style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold)),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
    );
  }
}

Widget _banner({required Color color, required IconData icon, required String title, required String body}) {
  return Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.15),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: color),
    ),
    child: Row(
      children: [
        Icon(icon, color: color, size: 28),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(color: color, fontWeight: FontWeight.bold)),
              const SizedBox(height: 2),
              Text(body, style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ],
          ),
        ),
      ],
    ),
  );
}

Widget _summary(StudentProvider students, VoidCallback? onTap) {
  return GestureDetector(
    onTap: onTap,
    child: Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      gradient: const LinearGradient(colors: [Color(0xFF1E3A8A), Color(0xFF0284C7)]),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Điểm danh hôm nay', style: TextStyle(color: Colors.white70)),
              const SizedBox(height: 4),
              Text(
                '${students.presentCount}/${students.totalCount} học sinh có mặt',
                style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
        const Icon(Icons.chevron_right, color: Colors.white, size: 32),
      ],
    ),
    ),
  );
}

Widget _sensor(String title, String value, IconData icon, Color color) {
  return Expanded(
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(height: 8),
          Text(value, style: TextStyle(color: color, fontSize: 18, fontWeight: FontWeight.bold)),
          Text(title, style: const TextStyle(color: Colors.white70, fontSize: 12)),
        ],
      ),
    ),
  );
}

Widget _actuatorCard({
  required IconData icon,
  required Color color,
  required String title,
  required bool auto,
  required bool isOn,
  required String rule,
  required ValueChanged<bool> onMode,
  required VoidCallback onPower,
}) {
  return Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xFF1E293B),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: isOn ? color : Colors.white12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
            Text(isOn ? 'BẬT' : 'TẮT', style: TextStyle(color: isOn ? color : Colors.white38, fontWeight: FontWeight.bold)),
          ],
        ),
        const SizedBox(height: 8),
        Text(rule, style: const TextStyle(color: Colors.white60, fontSize: 12)),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: _modeButton('Tự động', auto, color, () => onMode(true))),
            const SizedBox(width: 8),
            Expanded(child: _modeButton('Thủ công', !auto, Colors.orangeAccent, () => onMode(false))),
            const SizedBox(width: 8),
            Switch(value: isOn, activeThumbColor: color, onChanged: (_) => onPower()),
          ],
        ),
      ],
    ),
  );
}

Widget _modeButton(String label, bool selected, Color color, VoidCallback onTap) {
  return InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(10),
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: selected ? color.withValues(alpha: 0.2) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: selected ? color : Colors.white12),
      ),
      child: Text(label, style: TextStyle(color: selected ? color : Colors.white70, fontWeight: FontWeight.bold, fontSize: 12)),
    ),
  );
}

Widget _doorCard(DeviceProvider device) {
  final open = device.classroomDoorState;
  final body = device.classroomBody;
  final bodyText = body == null ? 'chưa đọc' : '${body.toStringAsFixed(1)}°C';
  return Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xFF1E293B),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: open ? Colors.greenAccent : Colors.white12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.door_front_door, color: Colors.greenAccent),
            const SizedBox(width: 8),
            const Expanded(child: Text('Cửa lớp', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
            Text(open ? 'MỞ' : 'ĐÓNG', style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold)),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'Mở khi nhận diện khuôn mặt hoặc quẹt thẻ, tự đóng sau 5 giây. Quẹt thẻ cần đo được thân nhiệt.',
          style: TextStyle(color: Colors.white60, fontSize: 12),
        ),
        const SizedBox(height: 6),
        Text('Thân nhiệt gần nhất: $bodyText', style: const TextStyle(color: Colors.white, fontSize: 13)),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: device.toggleClassroomDoor,
            child: Text(open ? 'Đóng cửa' : 'Mở cửa'),
          ),
        ),
      ],
    ),
  );
}

Widget _scheduleTile(BuildContext context) {
  return ListTile(
    tileColor: const Color(0xFF134E4A),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    leading: const Icon(Icons.record_voice_over, color: Colors.cyanAccent),
    title: const Text('Lịch phát thông báo', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
    subtitle: const Text('Loa tự đọc lời nhắc theo giờ học', style: TextStyle(color: Colors.white70)),
    trailing: const Icon(Icons.chevron_right, color: Colors.white70),
    onTap: () => showDialog(context: context, builder: (_) => const ScheduleManagementDialog()),
  );
}
