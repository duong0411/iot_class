import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/attendance_log.dart';
import 'auth_service.dart';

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

  String photoUrl(AttendanceLog log) => '$_url/${log.serverDay}/${log.id}/photo';

  Future<UploadResult> upload(AttendanceLog log) async {
    try {
      final headers = await authHeaders();
      if (headers == null) return UploadResult.signInRequired;
      final req = http.MultipartRequest('POST', Uri.parse(_url))
        ..headers.addAll(headers)
        ..fields.addAll({
          'id': log.id,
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
