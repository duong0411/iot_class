enum CheckInMethod { card, face }

class AttendanceLog {
  final String id;
  final String studentId;
  final String studentName;
  final String studentCode;
  final String className;
  final String rfidUid;
  final CheckInMethod method;
  final DateTime timestamp;

  /// null với dữ liệu cũ chưa ghi nhận trạng thái cửa.
  final bool? doorOpened;
  final double? score;
  final bool hasPhoto;

  /// Đã gửi lên máy chủ hay chưa.
  final bool synced;

  const AttendanceLog({
    required this.id,
    this.studentId = '',
    required this.studentName,
    this.studentCode = '',
    this.className = '',
    this.rfidUid = '',
    this.method = CheckInMethod.card,
    required this.timestamp,
    this.doorOpened,
    this.score,
    this.hasPhoto = false,
    this.synced = false,
  });

  AttendanceLog markSynced() => _copy(synced: true);
  AttendanceLog withStudentId(String id) => _copy(studentId: id);

  AttendanceLog _copy({String? studentId, bool? synced}) => AttendanceLog(
        id: id,
        studentId: studentId ?? this.studentId,
        studentName: studentName,
        studentCode: studentCode,
        className: className,
        rfidUid: rfidUid,
        method: method,
        timestamp: timestamp,
        doorOpened: doorOpened,
        score: score,
        hasPhoto: hasPhoto,
        synced: synced ?? this.synced,
      );

  /// Ngày theo giờ Việt Nam, trùng cách backend chia thư mục.
  String get serverDay => timestamp.toUtc().add(const Duration(hours: 7)).toIso8601String().substring(0, 10);

  Map<String, dynamic> toJson() => {
        'id': id,
        'studentId': studentId,
        'studentName': studentName,
        'studentCode': studentCode,
        'className': className,
        'rfidUid': rfidUid,
        'method': method == CheckInMethod.face ? 'face' : 'rfid',
        'timestamp': timestamp.toIso8601String(),
        'doorOpened': doorOpened,
        'score': score,
        'hasPhoto': hasPhoto,
        'synced': synced,
      };

  factory AttendanceLog.fromJson(Map<String, dynamic> json) => AttendanceLog(
        id: (json['id'] ?? '').toString(),
        studentId: (json['studentId'] ?? '').toString(),
        studentName: (json['studentName'] ?? '').toString(),
        studentCode: (json['studentCode'] ?? '').toString(),
        className: (json['className'] ?? '').toString(),
        rfidUid: (json['rfidUid'] ?? '').toString(),
        method: json['method'] == 'face' ? CheckInMethod.face : CheckInMethod.card,
        timestamp: DateTime.tryParse((json['timestamp'] ?? '').toString())?.toLocal() ?? DateTime.fromMillisecondsSinceEpoch(0),
        doorOpened: json['doorOpened'] as bool?,
        score: (json['score'] as num?)?.toDouble(),
        hasPhoto: json['hasPhoto'] == true,
        // Bản ghi từ phiên bản cũ không có id nên không gửi lên máy chủ.
        synced: json['synced'] == true || (json['id'] ?? '').toString().isEmpty,
      );
}
