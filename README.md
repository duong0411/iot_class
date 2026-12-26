# iot_classroom

App lớp học thông minh (Flutter) và backend điều khiển ESP32 qua MQTT.

- Chip firmware: CLASSROOM_01
- Portal WiFi: mạng SmartClassroom_ESP32, trang http://192.168.4.1
- Sketch: esp32.ino (RFID, cảm biến quang, DHT11, đèn, quạt, cửa)
- Backend Docker: classroom-backend cổng 3001
- MCP XiaoZhi lấy từ XIAOZHI_MCP_URL trong backend/.env

GitHub Actions trên nhánh main build APK và IPA.

## Điểm danh

Hai cách, cả hai đều ghi lịch sử và mở cửa:

- Thẻ RFID: mạch đọc thẻ rồi tự mở cửa, tự đóng sau 3 giây; app ghi điểm danh theo mã thẻ đã đăng ký.
- Khuôn mặt (1:N, mỗi người đăng ký một ảnh): app nhận diện ngay trên điện thoại rồi gửi lệnh mở cửa, tự đóng sau 5 giây.

Nhận diện: YuNet (tìm mặt) và SFace IR50 int8 (đặc trưng 256 chiều), chạy bằng ncnn trong
`native/face_engine` (C++), gọi từ Dart qua FFI. `hook/build.dart` tự tải ncnn và biên dịch
khi build Android/iOS. Tạo lại model bằng `tools/face_models/convert.py`.

Backend nhận lịch sử và ảnh tại `/api/schedule/attendance` (cần đăng nhập), lưu trong
volume `classroom_attendance`. Mỗi tài khoản chỉ xem được dữ liệu của mình.

Kiểm tra: `flutter test`, `node backend/test_attendance.js`,
`flutter test integration_test/face_engine_test.dart -d <thiết bị>`.
