import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:alot/core/face/face_camera.dart';
import 'package:alot/core/face/face_engine.dart';
import 'package:alot/core/models/attendance_log.dart';
import 'package:alot/core/models/node_model.dart';
import 'package:alot/core/models/student_model.dart';
import 'package:alot/core/providers/device_provider.dart';
import 'package:alot/core/providers/student_provider.dart';
import 'package:alot/core/services/attendance_service.dart';
import 'package:alot/core/services/mqtt_service.dart';
import 'package:alot/core/theme/app_theme.dart';
import 'package:alot/features/attendance/screens/attendance_screen.dart';
import 'package:alot/features/attendance/screens/face_checkin_screen.dart';
import 'package:alot/features/attendance/screens/face_enroll_screen.dart';
import 'package:alot/features/attendance/screens/student_form_screen.dart';
import 'package:alot/features/attendance/screens/students_screen.dart';
import 'package:alot/features/home/screens/classroom_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeService extends AttendanceService {
  UploadResult result = UploadResult.done;
  final uploads = <AttendanceLog>[];
  final photos = <String>{};
  @override
  Future<void> savePhoto(String id, List<int> jpeg) async => photos.add(id);
  @override
  Future<void> deletePhoto(String id) async => photos.remove(id);
  @override
  Future<UploadResult> upload(AttendanceLog log) async {
    if (result == UploadResult.done) uploads.add(log);
    return result;
  }
}

/// Không nối MQTT; ghi lại số lần mở cửa.
class FakeDevice extends ChangeNotifier implements DeviceProvider {
  bool online = true;
  int opened = 0;
  @override
  bool get isMqttConnected => online;
  @override
  bool get isClassroomDeviceOnline => online;
  @override
  bool openDoorForAttendance() {
    if (online) opened++;
    return online;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// Không nối broker thật; ghi lại lệnh gửi xuống mạch.
class FakeMqtt extends ChangeNotifier implements MqttService {
  final sent = <String>[];
  @override
  bool get isConnected => true;
  @override
  Future<bool> connect() async => true;
  @override
  Stream<Map<String, dynamic>> get messages => const Stream.empty();
  @override
  void subscribeNodes(List<NodeModel> nodes) {}
  @override
  void requestClassroomStatus() {}
  @override
  void disconnect() {}
  @override
  void publish(String topic, String message, {MqttQos qos = MqttQos.atMostOnce}) =>
      sent.add('${topic.split('/')[1]}=$message');
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakeCamera extends FaceCamera {
  FakeCamera(FaceResultHandler h) : super(onResult: h);
  @override
  bool get isReady => true;
  @override
  Future<void> start() async {}
  Future<void> frame(FaceResult r) => onResult(r, () async => Uint8List.fromList([0xff, 0xd8, 0xff]));
}

Float32List unit(int seed, {Float32List? near, double mix = 0}) {
  final rnd = Random(seed);
  final v = Float32List.fromList([for (var i = 0; i < 256; i++) rnd.nextDouble() - .5]);
  double norm(Float32List x) => sqrt(StudentProvider.similarity(x, x));
  final n = norm(v);
  for (var i = 0; i < 256; i++) {
    v[i] = v[i] / n * (near == null ? 1 : mix) + (near?[i] ?? 0);
  }
  final m = norm(v);
  for (var i = 0; i < 256; i++) {
    v[i] /= m;
  }
  return v;
}

FaceResult face(Float32List e, {double yaw = 0, int count = 1, double w = .5}) =>
    FaceResult(faceCount: count, w: w, h: .5, yaw: yaw, brightness: 120, sharpness: 200, embedding: e);

/// Chạy việc có dùng SharedPreferences bên trong testWidgets (đồng hồ giả).
Future<void> settle(WidgetTester t, Future<void> Function() work) async {
  unawaited(work());
  for (var i = 0; i < 6; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await t.pump();
  }
}

void main() {
  late FakeService service;
  late FakeDevice device;
  late StudentProvider students;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    service = FakeService();
    device = FakeDevice();
    students = StudentProvider(service: service);
    await students.ready;
  });
  tearDown(() => students.dispose());

  Widget app(Widget home) => MultiProvider(
        providers: [
          ChangeNotifierProvider<StudentProvider>.value(value: students),
          ChangeNotifierProvider<DeviceProvider>.value(value: device),
        ],
        child: MaterialApp(theme: AppTheme.darkTheme, home: home),
      );

  test('thẻ: đăng ký, chống trùng, điểm danh, thẻ lạ', () async {
    expect(await students.saveStudent(name: 'An', rfidUid: 'a1:b2 c3-d4'), isNull);
    expect(await students.saveStudent(name: 'Bình', rfidUid: 'A1B2C3D4'), contains('An'));
    await students.handleRFIDScanned('a1b2c3d4', doorOpened: true);
    expect(students.presentCount, 1);
    expect(students.logs.single.method, CheckInMethod.card);
    expect(students.logs.single.doorOpened, true);
    await students.handleRFIDScanned('FFFF0000');
    expect(students.unknownCard, 'FFFF0000');
    expect(students.logs.length, 1);
  });

  test('khuôn mặt: khớp đúng người, từ chối người lạ và trường hợp mập mờ', () async {
    final a = unit(1), b = unit(2);
    await students.saveStudent(name: 'An', faces: [a]);
    await students.saveStudent(name: 'Bình', faces: [b]);
    expect(students.matchFace(unit(3, near: a, mix: 1))!.student.name, 'An');
    expect(students.matchFace(unit(4)), isNull);
    final mid = Float32List.fromList([for (var i = 0; i < 256; i++) (a[i] + b[i]) / sqrt2]);
    expect(students.matchFace(mid), isNull);
  });

  test('dữ liệu còn nguyên sau khi mở lại app, đọc được dữ liệu phiên bản cũ', () async {
    final f = unit(1);
    await students.saveStudent(name: 'An', faces: [f], rfidUid: '01');
    final again = StudentProvider(service: service);
    await again.ready;
    expect(StudentProvider.similarity(again.students.single.faces.single, f), closeTo(1, 1e-5));
    again.dispose();

    SharedPreferences.setMockInitialValues({
      'classroom_students_db':
          '[{"id":"9","name":"Cũ","studentCode":"HS9","rfidUid":"AB","className":"10A1","isPresent":true,"lastCheckIn":"2020-01-01T08:00:00.000"}]',
      'classroom_attendance_logs':
          '[{"studentName":"Cũ","studentCode":"HS9","rfidUid":"AB","timestamp":"2020-01-01T08:00:00.000"}]',
    });
    final old = StudentProvider(service: service);
    await old.ready;
    expect(old.students.single.isPresent, false); // điểm danh ngày trước không tính hôm nay
    expect(old.logs.single.method, CheckInMethod.card);
    expect(old.pendingUploads, 0);
    old.dispose();
  });

  test('mất mạng thì giữ lại, có mạng thì gửi bù', () async {
    await students.saveStudent(name: 'An', faces: [unit(1)]);
    service.result = UploadResult.retry;
    await students.checkInByFace(FaceMatch(students.students.first, .8), doorOpened: true, photo: Uint8List(3));
    await pumpEventQueue();
    expect(students.pendingUploads, 1);
    expect(service.photos, hasLength(1));
    service.result = UploadResult.done;
    await students.syncLogs();
    expect(students.pendingUploads, 0);
    expect(service.uploads.single.hasPhoto, true);
  });

  testWidgets('quét mặt: hai khung liên tiếp mới mở cửa, không ghi trùng', (t) async {
    final a = unit(1);
    await settle(t, () => students.saveStudent(name: 'Nguyễn An', faces: [a]));
    late FakeCamera cam;
    await t.pumpWidget(app(FaceCheckInScreen(cameraBuilder: (h) => cam = FakeCamera(h))));
    await t.pump();

    await settle(t, () => cam.frame(face(unit(7))));
    await settle(t, () => cam.frame(face(unit(7))));
    expect(device.opened, 0);
    await settle(t, () => cam.frame(face(a)));
    expect(device.opened, 0);
    await settle(t, () => cam.frame(face(a)));
    await t.pump();
    expect(device.opened, 1);
    expect(find.text('Nguyễn An'), findsOneWidget);
    expect(find.text('Cửa đang mở, mời vào lớp'), findsOneWidget);
    expect(students.logs.single.hasPhoto, true);

    await t.pump(const Duration(seconds: 4));
    await settle(t, () => cam.frame(face(a)));
    await settle(t, () => cam.frame(face(a)));
    await t.pump();
    expect(device.opened, 1);
    expect(students.logs, hasLength(1));
    expect(find.text('Nguyễn An đã điểm danh'), findsOneWidget);
  });

  testWidgets('quét mặt khi mất kết nối: vẫn điểm danh và báo cửa chưa mở', (t) async {
    device.online = false;
    final a = unit(1);
    await settle(t, () => students.saveStudent(name: 'An', faces: [a]));
    late FakeCamera cam;
    await t.pumpWidget(app(FaceCheckInScreen(cameraBuilder: (h) => cam = FakeCamera(h))));
    await t.pump();
    await settle(t, () => cam.frame(face(a)));
    await settle(t, () => cam.frame(face(a)));
    await t.pump();
    expect(students.logs.single.doorOpened, false);
    expect(find.textContaining('Cửa chưa mở'), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('đăng ký mặt: đúng một ảnh nhìn thẳng, chặn nhiều người và mặt nghiêng', (t) async {
    final a = unit(1);
    late FakeCamera cam;
    Float32List? out;
    await t.pumpWidget(app(Builder(
      builder: (c) => TextButton(
        onPressed: () async => out = await Navigator.push(
            c, MaterialPageRoute(builder: (_) => FaceEnrollScreen(name: 'An', cameraBuilder: (h) => cam = FakeCamera(h)))),
        child: const Text('mở'),
      ),
    )));
    await t.tap(find.text('mở'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));

    unawaited(cam.frame(face(a, count: 2)));
    await t.pump();
    expect(find.text('Chỉ để một người trong khung'), findsOneWidget);
    unawaited(cam.frame(face(a, yaw: .4)));
    await t.pump();
    expect(find.text('Nhìn thẳng vào camera'), findsOneWidget);
    expect(out, isNull);
    unawaited(cam.frame(face(a)));
    unawaited(cam.frame(face(unit(2)))); // khung sau không được thay ảnh đã chụp
    await t.pump();
    expect(find.text('Đã chụp xong'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(out, same(a));
  });

  testWidgets('đăng ký mặt: từ chối khuôn mặt đã có chủ', (t) async {
    final a = unit(1);
    await settle(t, () => students.saveStudent(name: 'Bình', faces: [a]));
    late FakeCamera cam;
    Float32List? out;
    await t.pumpWidget(app(Scaffold(body: Builder(
      builder: (c) => TextButton(
        onPressed: () async => out = await Navigator.push(
            c, MaterialPageRoute(builder: (_) => FaceEnrollScreen(name: 'An', cameraBuilder: (h) => cam = FakeCamera(h)))),
        child: const Text('mở'),
      ),
    ))));
    await t.tap(find.text('mở'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    unawaited(cam.frame(face(a)));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(out, isNull);
    expect(find.textContaining('đã đăng ký cho Bình'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('form: nhận thẻ từ đầu đọc rồi lưu', (t) async {
    await t.pumpWidget(app(const StudentFormScreen()));
    await t.tap(find.text('Lưu học sinh'));
    await t.pump();
    expect(find.text('Vui lòng nhập họ và tên'), findsOneWidget);
    await t.enterText(find.byType(TextFormField).first, 'Lê Chi');
    await t.tap(find.text('Đăng ký thẻ'));
    await t.pump();
    expect(find.text('Hãy chạm thẻ vào đầu đọc ở cửa lớp'), findsOneWidget);
    await settle(t, () => students.handleRFIDScanned('0A0B0C0D', doorOpened: true));
    await t.pump();
    expect(find.text('Đã đăng ký, mã 0A0B0C0D'), findsOneWidget);
    await settle(t, () => t.tap(find.text('Lưu học sinh')));
    expect(students.byCard('0a0b0c0d')!.name, 'Lê Chi');
  });

  for (final size in [const Size(320, 568), const Size(412, 915)]) {
    testWidgets('không tràn giao diện ở ${size.width.toInt()}px, chữ to 1.3', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      t.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await settle(t, () => students.saveStudent(
          name: 'Nguyễn Hoàng Phương Thảo Nguyên', className: 'Lớp 10A1', studentCode: 'HS000123', rfidUid: '0102', faces: [unit(1)]));
      await settle(t, () => students.handleRFIDScanned('0102', doorOpened: true));
      await settle(t, () => students.handleRFIDScanned('99AA'));
      for (final s in [const AttendanceScreen(), const StudentsScreen(), StudentFormScreen(student: students.students.first)]) {
        await t.pumpWidget(app(s));
        await t.pump();
        expect(t.takeException(), isNull);
      }
    });
  }

  testWidgets('mạch CLASSROOM_01: đọc trạng thái, đảo relay, thẻ, bỏ qua mạch khác', (t) async {
    final mqtt = FakeMqtt();
    final d = DeviceProvider(mqtt: mqtt)..studentProvider = students;
    await settle(t, () => students.saveStudent(name: 'An', rfidUid: 'A1B2C3D4'));
    d.handleMessage('tele/CLASSROOM_02_temp/status', '{"value":99}');
    d.handleMessage('tele/CLASSROOM_02/status', 'online');
    expect(d.isClassroomDeviceOnline, false);
    d.handleMessage('tele/classroom_temp/status', '{"value":29.3}');
    d.handleMessage('tele/classroom_humi/status', '{"value":43.0}');
    d.handleMessage('tele/classroom_light/status', '{"value":"Yeu"}');
    d.handleMessage('tele/classroom_mode/status', '{"value":"MANUAL"}');
    d.handleMessage('tele/classroom_led/status', '{"value":"OFF"}');
    d.handleMessage('tele/classroom_fan/status', '{"value":"ON"}');
    d.handleMessage('tele/classroom_door/status', '{"value":90}');
    expect((d.classroomTemp, d.classroomHumi, d.classroomLightStatus), (29.3, 43.0, 'Yếu'));
    expect((d.isClassroomAuto, d.classroomLedState, d.classroomFanState, d.classroomDoorState), (false, true, false, true));
    expect((DeviceProvider.relayCommand(true), DeviceProvider.relayCommand(false)), ('OFF', 'ON'));
    await settle(t, () async => d.handleMessage('tele/classroom_rfid/status', '{"uid":"A1B2C3D4"}'));
    expect(students.logs.single.doorOpened, true);

    // Bấm công tắc khi đang tự động thì chuyển sang thủ công.
    d.setClassroomMode(true);
    d.toggleClassroomFan();
    expect((d.isClassroomAuto, d.classroomFanState), (false, true));
    d.toggleClassroomLed();
    expect(mqtt.sent, ['classroom_mode=AUTO', 'classroom_mode=MANUAL', 'classroom_fan=OFF', 'classroom_led=ON']);

    // Khuôn mặt: luôn gửi lệnh mở, tự đóng sau 5 giây kể cả khi cửa đang mở do quẹt thẻ.
    mqtt.sent.clear();
    expect(d.openDoorForAttendance(), true);
    await t.pump(const Duration(seconds: 4));
    expect(mqtt.sent, ['classroom_door=ON']);
    await t.pump(const Duration(seconds: 2));
    expect(mqtt.sent, ['classroom_door=ON', 'classroom_door=OFF']);
    // Cửa mở bằng nút trong app thì giữ nguyên.
    mqtt.sent.clear();
    d.toggleClassroomDoor();
    d.openDoorForAttendance();
    await t.pump(const Duration(seconds: 6));
    expect(mqtt.sent, ['classroom_door=ON']);
    // Mạch mất kết nối: không gửi lệnh mở.
    d.toggleClassroomDoor();
    d.handleMessage('tele/CLASSROOM_01/status', 'offline');
    await t.pump(const Duration(seconds: 2)); // không tự báo có kết nối lại
    mqtt.sent.clear();
    expect(d.openDoorForAttendance(), false);
    expect(mqtt.sent, isEmpty);

    for (final width in [320.0, 412.0]) {
      t.view.physicalSize = Size(width, 1600);
      t.view.devicePixelRatio = 1;
      t.platformDispatcher.textScaleFactorTestValue = 1.3;
      await t.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<StudentProvider>.value(value: students),
          ChangeNotifierProvider<DeviceProvider>.value(value: d),
        ],
        child: MaterialApp(theme: AppTheme.darkTheme, home: const ClassroomScreen()),
      ));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.text('29.3°C'), findsOneWidget);
      expect(find.textContaining('hân nhiệt'), findsNothing);
      expect(find.textContaining('CO2'), findsNothing);
    }
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(const SizedBox());
    d.dispose();
  });

  test('viết tắt tên', () {
    expect(const StudentModel(id: '1', name: 'Nguyễn Văn An').initials, 'NA');
    expect(const StudentModel(id: '1', name: ' ').initials, '?');
  });
}
