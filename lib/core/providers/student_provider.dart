import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/attendance_log.dart';
import '../models/student_model.dart';
import '../services/attendance_service.dart';

/// Một lần quẹt thẻ nhận từ đầu đọc. [student] là null khi thẻ chưa đăng ký.
class CardScan {
  final String uid;
  final StudentModel? student;
  final bool doorOpened;
  const CardScan(this.uid, this.student, this.doorOpened);
}

class FaceMatch {
  final StudentModel student;
  final double score;
  const FaceMatch(this.student, this.score);
}

class StudentProvider extends ChangeNotifier {
  static const String _storageKey = 'classroom_students_db';
  static const String _logStorageKey = 'classroom_attendance_logs';
  static const int _maxLogs = 2000;

  /// Đo trên 61.000 cặp ảnh khác người của LFW: điểm cao nhất 0,36. Cùng người trung bình 0,62.
  static const double faceThreshold = 0.42;
  static const double _faceMargin = 0.05;

  final AttendanceService _service;

  List<StudentModel> _students = [];
  List<StudentModel> get students => List.unmodifiable(_students);

  List<AttendanceLog> _logs = [];
  List<AttendanceLog> get logs => List.unmodifiable(_logs);

  String? _unknownCard;
  String? get unknownCard => _unknownCard;

  final _scans = StreamController<CardScan>.broadcast();
  Stream<CardScan> get cardScans => _scans.stream;

  bool _syncing = false;
  bool _signInRequired = false;
  bool get signInRequired => _signInRequired && pendingUploads > 0;
  int get pendingUploads => _logs.where((l) => !l.synced).length;

  int get presentCount => _students.where((s) => s.isPresent).length;
  int get totalCount => _students.length;

  late final Future<void> ready = _loadData();
  Timer? _syncTimer;

  StudentProvider({AttendanceService? service}) : _service = service ?? AttendanceService() {
    ready.then((_) => syncLogs());
    _syncTimer = Timer.periodic(const Duration(minutes: 2), (_) => syncLogs());
  }

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    _students = StudentModel.decodeList(prefs.getString(_storageKey) ?? '');
    try {
      final raw = prefs.getString(_logStorageKey);
      if (raw != null && raw.isNotEmpty) {
        _logs = [for (final l in jsonDecode(raw) as List) AttendanceLog.fromJson(l as Map<String, dynamic>)];
      }
    } catch (_) {
      _logs = [];
    }
    notifyListeners();
  }

  Future<void> _saveStudents() async =>
      (await SharedPreferences.getInstance()).setString(_storageKey, StudentModel.encodeList(_students));

  Future<void> _saveLogs() async => (await SharedPreferences.getInstance())
      .setString(_logStorageKey, jsonEncode([for (final l in _logs) l.toJson()]));

  static String normalizeUid(String uid) => uid.replaceAll(RegExp(r'[\s:-]'), '').toUpperCase();

  StudentModel? byCard(String uid) {
    final key = normalizeUid(uid);
    return key.isEmpty ? null : _students.where((s) => s.rfidUid == key).firstOrNull;
  }

  StudentModel? byId(String id) => _students.where((s) => s.id == id).firstOrNull;

  /// Thêm mới hoặc cập nhật. Trả về câu thông báo nếu không lưu được.
  Future<String?> saveStudent({
    String? id,
    required String name,
    String studentCode = '',
    String className = '',
    String rfidUid = '',
    List<Float32List> faces = const [],
  }) async {
    await ready;
    final uid = normalizeUid(rfidUid);
    final owner = byCard(uid);
    if (name.trim().isEmpty) return 'Vui lòng nhập họ và tên';
    if (owner != null && owner.id != id) return 'Thẻ này đã đăng ký cho ${owner.name}';

    final base = id == null ? null : byId(id);
    final student = StudentModel(
      id: base?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.trim(),
      studentCode: studentCode.trim(),
      className: className.trim(),
      rfidUid: uid,
      faces: faces,
      lastCheckIn: base?.lastCheckIn,
    );
    if (base == null) {
      _students.add(student);
    } else {
      _students[_students.indexOf(base)] = student;
    }
    if (_unknownCard == uid) _unknownCard = null;
    notifyListeners();
    await _saveStudents();
    return null;
  }

  Future<void> deleteStudent(String id) async {
    _students.removeWhere((s) => s.id == id);
    notifyListeners();
    await _saveStudents();
  }

  /// Tìm người giống nhất; null nếu chưa đủ chắc chắn.
  FaceMatch? matchFace(Float32List embedding, {String? ignoreId}) {
    StudentModel? best;
    var top = -1.0, second = -1.0;
    for (final s in _students) {
      if (s.id == ignoreId || !s.hasFace) continue;
      final score = s.faces.map((f) => similarity(f, embedding)).reduce(max);
      if (score > top) {
        second = top;
        top = score;
        best = s;
      } else if (score > second) {
        second = score;
      }
    }
    if (best == null || top < faceThreshold || top - second < _faceMargin) return null;
    return FaceMatch(best, top);
  }

  static double similarity(Float32List a, Float32List b) {
    if (a.length != b.length) return -1;
    var s = 0.0;
    for (var i = 0; i < a.length; i++) {
      s += a[i] * b[i];
    }
    return s;
  }

  Future<void> _record(StudentModel s, CheckInMethod method,
      {required bool doorOpened, double? score, Uint8List? photo}) async {
    final now = DateTime.now();
    final id = '${now.microsecondsSinceEpoch}_${Random.secure().nextInt(1 << 32).toRadixString(16)}';
    final log = AttendanceLog(
      id: id,
      studentId: s.id,
      studentName: s.name,
      studentCode: s.studentCode,
      className: s.className,
      rfidUid: method == CheckInMethod.card ? s.rfidUid : '',
      method: method,
      timestamp: now,
      doorOpened: doorOpened,
      score: score,
      hasPhoto: photo != null,
    );
    // Lưu ảnh trước khi thêm log để lượt gửi định kỳ không gửi thiếu ảnh.
    if (photo != null) {
      try {
        await _service.savePhoto(id, photo);
      } catch (_) {/* hết bộ nhớ: vẫn giữ lượt điểm danh */}
    }
    final i = _students.indexWhere((x) => x.id == s.id);
    if (i != -1) _students[i] = _students[i].copyWith(lastCheckIn: now);
    _logs.insert(0, log);
    if (_logs.length > _maxLogs) _logs.removeRange(_maxLogs, _logs.length);
    notifyListeners();
    await _saveStudents();
    await _saveLogs();
    unawaited(syncLogs());
  }

  Future<void> checkInByFace(FaceMatch m, {required bool doorOpened, Uint8List? photo}) =>
      _record(m.student, CheckInMethod.face, doorOpened: doorOpened, score: m.score, photo: photo);

  /// Đầu đọc ngoài cửa báo có thẻ. [doorOpened] do mạch quyết định theo thân nhiệt.
  Future<void> handleRFIDScanned(String rawUid, {bool doorOpened = false}) async {
    await ready;
    final uid = normalizeUid(rawUid);
    if (uid.isEmpty) return;
    final student = byCard(uid);
    _unknownCard = student == null ? uid : null;
    _scans.add(CardScan(uid, student, doorOpened));
    if (student == null) {
      notifyListeners();
    } else {
      await _record(student, CheckInMethod.card, doorOpened: doorOpened);
    }
  }

  void clearUnknownCard() {
    _unknownCard = null;
    notifyListeners();
  }

  Future<void> syncLogs() async {
    if (_syncing) return;
    _syncing = true;
    try {
      for (final log in _logs.where((l) => !l.synced).toList().reversed) {
        final r = await _service.upload(log);
        if (r != UploadResult.done) {
          _signInRequired = r == UploadResult.signInRequired;
          break;
        }
        _signInRequired = false;
        final i = _logs.indexWhere((l) => l.id == log.id);
        if (i != -1) _logs[i] = _logs[i].markSynced();
        await _saveLogs();
      }
    } finally {
      _syncing = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> clearAttendanceLogs() async {
    final pending = _logs.where((l) => !l.synced && l.hasPhoto).toList();
    _logs = [];
    notifyListeners();
    await _saveLogs();
    for (final l in pending) {
      await _service.deletePhoto(l.id);
    }
  }

  AttendanceService get service => _service;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _syncTimer?.cancel();
    _scans.close();
    super.dispose();
  }
}
