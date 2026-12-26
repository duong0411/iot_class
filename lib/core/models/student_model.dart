import 'dart:convert';
import 'dart:typed_data';

class StudentModel {
  final String id;
  final String name;
  final String studentCode;
  final String rfidUid;
  final String className;

  /// Đặc trưng khuôn mặt (không phải ảnh), mỗi phần tử dài 256.
  final List<Float32List> faces;
  final DateTime? lastCheckIn;

  /// Tài khoản có email trong danh sách này được xem lịch sử của học sinh.
  final List<String> parentEmails;

  /// Thông tin (trừ khuôn mặt) đã có trên máy chủ hay chưa.
  final bool synced;

  const StudentModel({
    required this.id,
    required this.name,
    this.studentCode = '',
    this.rfidUid = '',
    this.className = '',
    this.faces = const [],
    this.lastCheckIn,
    this.parentEmails = const [],
    this.synced = false,
  });

  bool get hasCard => rfidUid.isNotEmpty;
  bool get hasFace => faces.isNotEmpty;

  /// Có mặt nghĩa là đã điểm danh trong hôm nay; sang ngày mới tự về vắng.
  bool get isPresent => isSameDay(lastCheckIn, DateTime.now());

  String get initials {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    final last = String.fromCharCode(parts.last.runes.first);
    return (parts.length == 1 ? last : String.fromCharCode(parts.first.runes.first) + last).toUpperCase();
  }

  StudentModel copyWith({
    String? name,
    String? studentCode,
    String? rfidUid,
    String? className,
    List<Float32List>? faces,
    DateTime? lastCheckIn,
    List<String>? parentEmails,
    bool? synced,
    String? id,
  }) {
    return StudentModel(
      id: id ?? this.id,
      name: name ?? this.name,
      studentCode: studentCode ?? this.studentCode,
      rfidUid: rfidUid ?? this.rfidUid,
      className: className ?? this.className,
      faces: faces ?? this.faces,
      lastCheckIn: lastCheckIn ?? this.lastCheckIn,
      parentEmails: parentEmails ?? this.parentEmails,
      synced: synced ?? this.synced,
    );
  }

  bool sameInfo(StudentModel o) =>
      name == o.name &&
      studentCode == o.studentCode &&
      className == o.className &&
      rfidUid == o.rfidUid &&
      parentEmails.join(',') == o.parentEmails.join(',');

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'studentCode': studentCode,
        'rfidUid': rfidUid,
        'className': className,
        'faces': [for (final f in faces) base64Encode(f.buffer.asUint8List(f.offsetInBytes, f.lengthInBytes))],
        'lastCheckIn': lastCheckIn?.toIso8601String(),
        'parentEmails': parentEmails,
        'synced': synced,
      };

  factory StudentModel.fromJson(Map<String, dynamic> json) {
    return StudentModel(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      studentCode: (json['studentCode'] ?? '').toString(),
      rfidUid: (json['rfidUid'] ?? '').toString().trim().toUpperCase(),
      className: (json['className'] ?? '').toString(),
      faces: [
        for (final f in (json['faces'] as List? ?? const []).take(1)) // mỗi người một ảnh đăng ký
          Float32List.sublistView(Uint8List.fromList(base64Decode(f as String))),
      ],
      lastCheckIn: DateTime.tryParse((json['lastCheckIn'] ?? '').toString()),
      parentEmails: [for (final e in (json['parentEmails'] as List? ?? const [])) e.toString()],
      synced: json['synced'] == true,
    );
  }

  static String encodeList(List<StudentModel> students) => jsonEncode([for (final s in students) s.toJson()]);

  static List<StudentModel> decodeList(String rawJson) {
    if (rawJson.isEmpty) return [];
    try {
      return [for (final item in jsonDecode(rawJson) as List) StudentModel.fromJson(item as Map<String, dynamic>)];
    } catch (_) {
      return [];
    }
  }
}

bool isSameDay(DateTime? a, DateTime b) => a != null && a.year == b.year && a.month == b.month && a.day == b.day;
