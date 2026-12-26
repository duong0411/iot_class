// Nhận diện khuôn mặt trên thiết bị: YuNet (tìm mặt) + IR50 int8 (đặc trưng 256 chiều), chạy bằng ncnn.
// Giao diện C thuần để Dart gọi qua FFI. Bố cục struct phải khớp lib/core/face/face_bindings.dart.
#pragma once
#include <stdint.h>

#if defined(_WIN32)
#define FE_API extern "C" __declspec(dllexport)
#else
#define FE_API extern "C" __attribute__((visibility("default"), used))
#endif

#define FE_EMBEDDING_SIZE 256

enum FeFormat { FE_YUV420 = 0, FE_BGRA = 1, FE_RGB = 2 };

struct FeImage {
  const uint8_t* plane0;  // Y, hoặc BGRA/RGB
  const uint8_t* plane1;  // U
  const uint8_t* plane2;  // V
  int32_t width;
  int32_t height;
  int32_t stride0;
  int32_t stride_uv;
  int32_t pixel_stride_uv;
  int32_t format;
  int32_t rotation;  // góc xoay theo chiều kim đồng hồ để ảnh đứng thẳng: 0/90/180/270
};

struct FeResult {
  int32_t face_count;
  int32_t has_embedding;
  float score;
  float x, y, w, h;  // khung mặt lớn nhất, theo tỉ lệ ảnh đã xoay (0..1)
  float yaw;         // -1..1, 0 là nhìn thẳng
  float roll;        // độ nghiêng đầu
  float brightness;  // 0..255
  float sharpness;   // phương sai Laplacian của mặt đã căn
  float embedding[FE_EMBEDDING_SIZE];  // đã chuẩn hoá L2
};

// Bộ nhớ model (.bin) phải còn sống tới khi gọi fe_destroy. Trả về null nếu lỗi.
FE_API void* fe_create(const char* det_param, const uint8_t* det_bin,
                       const char* rec_param, const uint8_t* rec_bin, int32_t threads);
FE_API void fe_destroy(void* engine);

// 0 = thành công, số âm = lỗi. want_embedding = 0 thì chỉ tìm mặt.
FE_API int32_t fe_process(void* engine, const FeImage* image, int32_t want_embedding, FeResult* out);

// Chép khung hình gần nhất của fe_process (RGB, đã xoay đứng), thu nhỏ sao cho cạnh dài <= max_side.
// rgb phải chứa được max_side * max_side * 3 byte. Trả về 0 nếu thành công.
FE_API int32_t fe_snapshot(void* engine, int32_t max_side, uint8_t* rgb, int32_t* width, int32_t* height);
