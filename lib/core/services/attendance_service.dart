import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/attendance_log.dart';
import '../models/student_model.dart';
import 'auth_service.dart';

/// Tài khoản quản lý thấy cả lớp; phụ huynh chỉ thấy các con của mình. Máy chủ quyết định vai trò.
class ClassroomAccount {
  final bool isAdmin;
  final List<StudentModel> children;
  const ClassroomAccount({required this.isAdmin, this.children = const []});
}

enum UploadResult { done, retry, signInRequired }

/// Gửi lượt điểm danh và ảnh về backend. Ảnh chờ gửi nằm trong bộ nhớ riêng của app
/// và được xoá ngay khi máy chủ đã nhận.
class AttendanceService {
  static const String _url = '${AuthService.apiRoot}/schedule/attendance';

  Future<File> _photoFile(String id) async {
    final dir = Directory('${(await getApplicationSupportDirectory()).path}/attendance');
    await dir.create(recursive: true);
    return File('${dir.path}/$id.jpg');
  }

  Future<void> savePhoto(String id, List<int> jpeg) async => (await _photoFile(id)).writeAsBytes(jpeg, flush: true);

  Future<void> deletePhoto(String id) async {
    final f = await _photoFile(id);
    if (await f.exists()) await f.delete();
  }

  Future<File?> pendingPhoto(String id) async {
    final f = await _photoFile(id);
    return await f.exists() ? f : null;
  }

  Future<Map<String, String>?> authHeaders() async {
    final token = (await SharedPreferences.getInstance()).getString('auth_token');
    return token == null ? null : {'Authorization': 'Bearer $token'};
  }

  /// Mã tài khoản đang đăng nhập, đọc từ token.
  Future<String?> accountId() async {
    try {
      final token = (await SharedPreferences.getInstance()).getString('auth_token');
      final body = utf8.decode(base64Url.decode(base64Url.normalize(token!.split('.')[1])));
      return (jsonDecode(body) as Map)['id']?.toString();
    } catch (_) {
      return null;
    }
  }

  Future<(int, Map<String, dynamic>)> _json(String method, String path, [Object? body]) async {
    final headers = await authHeaders();
    if (headers == null) return (401, const <String, dynamic>{});
    final req = http.Request(method, Uri.parse('$_url$path'))..headers.addAll(headers);
    if (body != null) {
      req
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode(body);
    }
    try {
      final res = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 15)))
          .timeout(const Duration(seconds: 15));
      final data = (jsonDecode(utf8.decode(res.bodyBytes)) as Map)['data'];
      return (res.statusCode, data is Map<String, dynamic> ? data : const <String, dynamic>{});
    } catch (_) {
      return (0, const <String, dynamic>{});
    }
  }

  static UploadResult _result(int status) => switch (status) {
        200 || 201 => UploadResult.done,
        401 => UploadResult.signInRequired,
        _ => UploadResult.retry,
      };

  static List<StudentModel> _students(dynamic list) => [
        for (final s in (list as List? ?? const [])) StudentModel.fromJson({...s as Map<String, dynamic>, 'synced': true}),
      ];

  Future<(UploadResult, ClassroomAccount?)> fetchAccount() async {
    final (status, data) = await _json('GET', '/me');
    if (status != 200) return (_result(status), null);
    return (
      UploadResult.done,
      ClassroomAccount(isAdmin: data['role'] == 'admin', children: _students(data['children'])),
    );
  }

  Future<(UploadResult, List<StudentModel>)> fetchStudents() async {
    final (status, data) = await _json('GET', '/students');
    return (_result(status), _students(data['students']));
  }

  /// Trả về học sinh đang giữ thẻ nếu thẻ bị trùng trên máy chủ.
  Future<(UploadResult, StudentModel?)> saveStudent(StudentModel s) async {
    final (status, data) = await _json('PUT', '/students/${s.id}', {
      'name': s.name,
      'studentCode': s.studentCode,
      'className': s.className,
      'rfidUid': s.rfidUid,
      'parentEmails': s.parentEmails,
    });
    return (_result(status), status == 409 ? _students([data['student']]).first : null);
  }

  Future<UploadResult> deleteStudent(String id) async => _result((await _json('DELETE', '/students/$id')).$1);

  /// Lịch sử tài khoản được phép xem từ ngày [since], gồm lượt do điện thoại khác gửi lên.
  Future<(UploadResult, List<AttendanceLog>)> fetch(DateTime since) async {
    try {
      final headers = await authHeaders();
      if (headers == null) return (UploadResult.signInRequired, const <AttendanceLog>[]);
      final day = since.toUtc().add(const Duration(hours: 7)).toIso8601String().substring(0, 10);
      final res = await http.get(Uri.parse('$_url?since=$day'), headers: headers).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) {
        return (res.statusCode == 401 ? UploadResult.signInRequired : UploadResult.retry, const <AttendanceLog>[]);
      }
      final records = jsonDecode(utf8.decode(res.bodyBytes))['data']['records'] as List;
      return (
        UploadResult.done,
        [for (final r in records) AttendanceLog.fromJson({...r as Map<String, dynamic>, 'synced': true})],
      );
    } catch (_) {
      return (UploadResult.retry, const <AttendanceLog>[]);
    }
  }

  String photoUrl(AttendanceLog log) => '$_url/${log.serverDay}/${log.id}/photo';

  Future<UploadResult> upload(AttendanceLog log) async {
    try {
      final headers = await authHeaders();
      if (headers == null) return UploadResult.signInRequired;
      final req = http.MultipartRequest('POST', Uri.parse(_url))
        ..headers.addAll(headers)
        ..fields.addAll({
          'id': log.id,
          'studentId': log.studentId,
          'studentName': log.studentName,
          'studentCode': log.studentCode,
          'className': log.className,
          'method': log.method == CheckInMethod.face ? 'face' : 'rfid',
          'rfidUid': log.rfidUid,
          'doorOpened': '${log.doorOpened ?? false}',
          'timestamp': log.timestamp.toUtc().toIso8601String(),
          if (log.score != null) 'score': log.score!.toStringAsFixed(3),
        });
      final photo = await pendingPhoto(log.id);
      if (photo != null) {
        req.files.add(http.MultipartFile.fromBytes('photo', await photo.readAsBytes(),
            filename: '${log.id}.jpg', contentType: MediaType('image', 'jpeg')));
      }
      final res = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 20)))
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200 || res.statusCode == 201) {
        if (photo != null) await photo.delete();
        return UploadResult.done;
      }
      return res.statusCode == 401 ? UploadResult.signInRequired : UploadResult.retry;
    } catch (_) {
      return UploadResult.retry; // mất mạng: giữ lại để gửi sau
    }
  }
}
