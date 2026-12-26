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
  static const String _clearedKey = 'attendance_cleared_at';
  static const String _deletedKey = 'classroom_students_deleted';
  static const String _accountKey = 'attendance_account';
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

  /// Chỉ bật khi tài khoản quản lý đang ở màn hình chính.
  bool active = false;
  bool _syncing = false;
  bool _signInRequired = false;
  bool get signInRequired => _signInRequired;
  int get pendingUploads => _logs.where((l) => !l.synced).length;

  int get presentCount => _students.where((s) => s.isPresent).length;
  int get totalCount => _students.length;

  late final Future<void> ready = _loadData();
  Timer? _syncTimer;

  StudentProvider({AttendanceService? service}) : _service = service ?? AttendanceService() {
    _syncTimer = Timer.periodic(const Duration(seconds: 30), (_) => syncLogs(full: false));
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
    List<String> parentEmails = const [],
  }) async {
    await ready;
    final uid = normalizeUid(rfidUid);
    final owner = byCard(uid);
    if (name.trim().isEmpty) return 'Vui lòng nhập họ và tên';
    if (owner != null && owner.id != id) return 'Thẻ này đã đăng ký cho ${owner.name}';

    final base = id == null ? null : byId(id);
    final student = StudentModel(
      id: base?.id ?? _newId(),
      name: name.trim(),
      studentCode: studentCode.trim(),
      className: className.trim(),
      rfidUid: uid,
      faces: faces,
      lastCheckIn: base?.lastCheckIn,
      parentEmails: parentEmails,
    );
    if (base == null) {
      _students.add(student);
    } else {
      _students[_students.indexOf(base)] = student;
    }
    if (_unknownCard == uid) _unknownCard = null;
    notifyListeners();
    await _saveStudents();
    unawaited(syncLogs(full: false));
    return null;
  }

  Future<void> deleteStudent(String id) async {
    _students.removeWhere((s) => s.id == id);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_deletedKey, [...?prefs.getStringList(_deletedKey), id]);
    await _saveStudents();
    unawaited(syncLogs(full: false));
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

  static String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch}_${Random.secure().nextInt(1 << 32).toRadixString(16)}';

  Future<void> _record(StudentModel s, CheckInMethod method,
      {required bool doorOpened, double? score, Uint8List? photo}) async {
    final now = DateTime.now();
    final id = _newId();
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
    unawaited(syncLogs(full: false));
  }

  Future<void> checkInByFace(FaceMatch m, {required bool doorOpened, Uint8List? photo}) =>
      _record(m.student, CheckInMethod.face, doorOpened: doorOpened, score: m.score, photo: photo);

  /// Đầu đọc ngoài cửa báo có thẻ.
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

  /// Gửi lượt còn chờ rồi tải lượt của các điện thoại khác dùng chung tài khoản.
  /// [full]: tải 30 ngày; ngược lại chỉ hôm qua và hôm nay cho nhẹ mạng.
  Future<void> syncLogs({bool full = true}) async {
    await ready;
    if (_syncing || !active || _disposed) return;
    _syncing = true;
    try {
      await _checkAccount();
      await _syncStudents();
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
      final (result, remote) = await _service.fetch(DateTime.now().subtract(Duration(days: full ? 30 : 1)));
      if (result != UploadResult.retry) _signInRequired = result == UploadResult.signInRequired;
      await _merge(remote);
      await _refreshPresence();
    } finally {
      _syncing = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Đổi tài khoản: bỏ lịch sử đã đồng bộ của tài khoản trước khỏi máy này.
  Future<void> _checkAccount() async {
    final account = await _service.accountId();
    if (account == null) return;
    final prefs = await SharedPreferences.getInstance();
    final previous = prefs.getString(_accountKey);
    if (previous == account) return;
    if (previous != null) {
      _logs.removeWhere((l) => l.synced);
      await prefs.remove(_clearedKey);
      await _saveLogs();
    }
    await prefs.setString(_accountKey, account);
  }

  Future<void> _merge(List<AttendanceLog> remote) async {
    if (remote.isEmpty) return;
    final cleared = (await SharedPreferences.getInstance()).getInt(_clearedKey) ?? 0;
    final ids = {for (final l in _logs) l.id};
    var changed = false;
    for (final r in remote) {
      if (ids.contains(r.id) || r.timestamp.millisecondsSinceEpoch <= cleared || _logs.any((l) => _sameCardScan(l, r))) continue;
      _logs.add(r);
      ids.add(r.id);
      changed = true;
    }
    if (!changed) return;
    _logs.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    if (_logs.length > _maxLogs) _logs.removeRange(_maxLogs, _logs.length);
    await _saveLogs();
  }

  /// Có mặt hôm nay tính cả lượt điểm danh ở điện thoại khác hoặc do máy chủ ghi.
  Future<void> _refreshPresence() async {
    final now = DateTime.now();
    var changed = false;
    for (final l in _logs.where((l) => isSameDay(l.timestamp, now))) {
      final i = _students.indexWhere((s) => _isOwner(s, l));
      if (i != -1 && (_students[i].lastCheckIn?.isBefore(l.timestamp) ?? true)) {
        _students[i] = _students[i].copyWith(lastCheckIn: l.timestamp);
        changed = true;
      }
    }
    if (changed) await _saveStudents();
  }

  /// Danh sách học sinh dùng chung giữa các máy quản lý; khuôn mặt chỉ nằm trên máy đã đăng ký.
  Future<void> _syncStudents() async {
    final prefs = await SharedPreferences.getInstance();
    for (final id in [...?prefs.getStringList(_deletedKey)]) {
      if (await _service.deleteStudent(id) != UploadResult.done) return;
      await prefs.setStringList(_deletedKey, [...?prefs.getStringList(_deletedKey)]..remove(id));
    }
    for (final s in _students.where((s) => !s.synced).toList()) {
      final (result, holder) = await _service.saveStudent(s);
      final i = _students.indexWhere((x) => x.id == s.id);
      if (i == -1) continue;
      if (result == UploadResult.done) {
        if (_students[i].sameInfo(s)) _students[i] = _students[i].copyWith(synced: true);
      } else if (holder != null && holder.name.toLowerCase() == s.name.toLowerCase()) {
        _adopt(i, holder);
      } else if (result == UploadResult.signInRequired) {
        return;
      }
    }

    final (result, remote) = await _service.fetchStudents();
    if (result == UploadResult.done) {
      final deleted = prefs.getStringList(_deletedKey) ?? const [];
      final remoteIds = {for (final r in remote) r.id};
      _students = [
        // Đã có trên máy chủ mà nay không còn: máy khác đã xóa.
        for (final s in _students)
          if (!s.synced)
            s
          else if (remoteIds.contains(s.id))
            _withInfo(s, remote.firstWhere((r) => r.id == s.id)),
        for (final r in remote)
          if (byId(r.id) == null && !deleted.contains(r.id)) r,
      ];
    }
    await _saveStudents();
  }

  static StudentModel _withInfo(StudentModel local, StudentModel info) =>
      info.copyWith(faces: local.faces, lastCheckIn: local.lastCheckIn, synced: true);

  /// Cùng một học sinh từng được đăng ký riêng trên hai máy: dùng chung mã của máy chủ.
  void _adopt(int i, StudentModel holder) {
    final oldId = _students[i].id;
    final merged = _withInfo(_students[i], holder);
    _students
      ..removeAt(i)
      ..removeWhere((s) => s.id == holder.id)
      ..add(merged);
    _logs = [for (final l in _logs) l.studentId == oldId ? l.withStudentId(holder.id) : l];
  }

  /// Hai điện thoại cùng nghe đầu đọc ghi cùng một lượt quẹt thẻ.
  static bool _sameCardScan(AttendanceLog a, AttendanceLog b) =>
      a.method == CheckInMethod.card &&
      b.method == CheckInMethod.card &&
      a.rfidUid.isNotEmpty &&
      a.rfidUid == b.rfidUid &&
      a.timestamp.difference(b.timestamp).abs() < const Duration(seconds: 10);

  /// Lượt cũ có thể không kèm mã học sinh: so theo thẻ hoặc thông tin.
  static bool _isOwner(StudentModel s, AttendanceLog l) => l.studentId.isNotEmpty
      ? s.id == l.studentId
      : (l.rfidUid.isNotEmpty && s.rfidUid == l.rfidUid) ||
      (s.name.toLowerCase() == l.studentName.toLowerCase() &&
          s.studentCode == l.studentCode &&
          s.className == l.className);

  Future<void> clearAttendanceLogs() async {
    // Nhớ thời điểm xóa để lần đồng bộ sau không tải lại.
    await (await SharedPreferences.getInstance()).setInt(_clearedKey, DateTime.now().millisecondsSinceEpoch);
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
