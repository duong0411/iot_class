#include "face_engine.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <memory>
#include <vector>

#include "net.h"

namespace {

constexpr int kDetSize = 320;
constexpr int kCrop = 112;
constexpr float kDetScore = 0.7f;
constexpr float kNms = 0.3f;

// Vị trí chuẩn của mắt, mũi, khoé miệng trên ảnh 112x112 mà IR50 được huấn luyện.
constexpr float kTemplate[10] = {38.2946f, 51.6963f, 73.5318f, 51.5014f, 56.0252f,
                                 71.7366f, 41.5493f, 92.3655f, 70.7299f, 92.2041f};

struct Face {
  float x, y, w, h, score;
  float kps[10];
};

struct Engine {
  ncnn::Net det;
  ncnn::Net rec;
  std::vector<uint8_t> rgb;
  std::vector<uint8_t> small;
  int width = 0;
  int height = 0;
};

inline uint8_t clamp8(int v) { return static_cast<uint8_t>(v < 0 ? 0 : (v > 255 ? 255 : v)); }

bool valid(const FeImage& im) {
  if (!im.plane0 || im.width < 32 || im.height < 32 || im.width > 8192 || im.height > 8192) return false;
  if (im.rotation != 0 && im.rotation != 90 && im.rotation != 180 && im.rotation != 270) return false;
  switch (im.format) {
    case FE_YUV420:
      return im.plane1 && im.plane2 && im.stride0 >= im.width && im.pixel_stride_uv >= 1 &&
             im.stride_uv >= (im.width / 2 - 1) * im.pixel_stride_uv + 1;
    case FE_BGRA:
      return im.stride0 >= im.width * 4;
    case FE_RGB:
      return im.stride0 >= im.width * 3;
    default:
      return false;
  }
}

// Đổi sang RGB và xoay đứng trong một lượt.
void to_upright_rgb(const FeImage& im, std::vector<uint8_t>& out, int& ow, int& oh) {
  const int w = im.width, h = im.height;
  const bool swap = im.rotation == 90 || im.rotation == 270;
  ow = swap ? h : w;
  oh = swap ? w : h;
  out.resize(static_cast<size_t>(ow) * oh * 3);

  ptrdiff_t start = 0, dx = 3, dy = static_cast<ptrdiff_t>(ow) * 3;
  const ptrdiff_t row = static_cast<ptrdiff_t>(ow) * 3;
  if (im.rotation == 90) {
    start = static_cast<ptrdiff_t>(ow - 1) * 3; dx = row; dy = -3;
  } else if (im.rotation == 180) {
    start = static_cast<ptrdiff_t>(oh - 1) * row + static_cast<ptrdiff_t>(ow - 1) * 3; dx = -3; dy = -row;
  } else if (im.rotation == 270) {
    start = static_cast<ptrdiff_t>(oh - 1) * row; dx = -row; dy = 3;
  }

  for (int j = 0; j < h; j++) {
    uint8_t* d = out.data() + start + dy * j;
    const uint8_t* s = im.plane0 + static_cast<ptrdiff_t>(im.stride0) * j;
    if (im.format == FE_YUV420) {
      const ptrdiff_t cj = std::min(j / 2, std::max(h / 2 - 1, 0));
      const uint8_t* pu = im.plane1 + cj * im.stride_uv;
      const uint8_t* pv = im.plane2 + cj * im.stride_uv;
      const int cmax = std::max(w / 2 - 1, 0);
      for (int i = 0; i < w; i++, d += dx) {
        const int c = std::min(i / 2, cmax) * im.pixel_stride_uv;
        const int y = s[i] << 10, u = pu[c] - 128, v = pv[c] - 128;
        d[0] = clamp8((y + 1436 * v) >> 10);
        d[1] = clamp8((y - 352 * u - 731 * v) >> 10);
        d[2] = clamp8((y + 1815 * u) >> 10);
      }
    } else {
      const int step = im.format == FE_BGRA ? 4 : 3;
      const int r = im.format == FE_BGRA ? 2 : 0;
      for (int i = 0; i < w; i++, d += dx, s += step) {
        d[0] = s[r]; d[1] = s[1]; d[2] = s[2 - r];
      }
    }
  }
}

float iou(const Face& a, const Face& b) {
  const float iw = std::min(a.x + a.w, b.x + b.w) - std::max(a.x, b.x);
  const float ih = std::min(a.y + a.h, b.y + b.h) - std::max(a.y, b.y);
  if (iw <= 0 || ih <= 0) return 0;
  const float i = iw * ih;
  return i / (a.w * a.h + b.w * b.h - i);
}

int detect(Engine& e, int w, int h, std::vector<Face>& faces) {
  const float scale = static_cast<float>(kDetSize) / std::max(w, h);
  const int sw = std::max(1, std::min(kDetSize, static_cast<int>(std::lround(w * scale))));
  const int sh = std::max(1, std::min(kDetSize, static_cast<int>(std::lround(h * scale))));
  e.small.resize(static_cast<size_t>(sw) * sh * 3);
  ncnn::resize_bilinear_c3(e.rgb.data(), w, h, e.small.data(), sw, sh);
  ncnn::Mat img = ncnn::Mat::from_pixels(e.small.data(), ncnn::Mat::PIXEL_RGB2BGR, sw, sh);
  ncnn::Mat in;
  ncnn::copy_make_border(img, in, 0, kDetSize - sh, 0, kDetSize - sw, ncnn::BORDER_CONSTANT, 0.f);

  ncnn::Extractor ex = e.det.create_extractor();
  if (ex.input("in0", in)) return -3;

  std::vector<Face> found;
  const float rx = static_cast<float>(w) / sw, ry = static_cast<float>(h) / sh;
  for (int k = 0; k < 3; k++) {
    static const char* const names[4][3] = {{"out0", "out1", "out2"}, {"out3", "out4", "out5"},
                                            {"out6", "out7", "out8"}, {"out9", "out10", "out11"}};
    const int stride = 8 << k, cols = kDetSize / stride;
    ncnn::Mat cls, obj, box, kps;
    if (ex.extract(names[0][k], cls) || ex.extract(names[1][k], obj) || ex.extract(names[2][k], box) ||
        ex.extract(names[3][k], kps))
      return -4;
    if (cls.h != cols * cols || obj.h != cls.h || box.h != cls.h || kps.h != cls.h || box.w != 4 || kps.w != 10)
      return -5;
    for (int i = 0; i < cols * cols; i++) {
      const float s = std::sqrt(std::min(std::max(cls.row(i)[0], 0.f), 1.f) * std::min(std::max(obj.row(i)[0], 0.f), 1.f));
      if (!(s >= kDetScore)) continue;
      const float cx = static_cast<float>(i % cols), cy = static_cast<float>(i / cols);
      const float* b = box.row(i);
      const float* p = kps.row(i);
      Face f;
      f.score = s;
      f.w = std::exp(b[2]) * stride * rx;
      f.h = std::exp(b[3]) * stride * ry;
      f.x = (cx + b[0]) * stride * rx - f.w / 2;
      f.y = (cy + b[1]) * stride * ry - f.h / 2;
      for (int j = 0; j < 5; j++) {
        f.kps[2 * j] = (cx + p[2 * j]) * stride * rx;
        f.kps[2 * j + 1] = (cy + p[2 * j + 1]) * stride * ry;
      }
      found.push_back(f);
    }
  }
  std::sort(found.begin(), found.end(), [](const Face& a, const Face& b) { return a.score > b.score; });
  for (const Face& f : found) {
    if (std::none_of(faces.begin(), faces.end(), [&](const Face& g) { return iou(f, g) > kNms; })) faces.push_back(f);
  }
  return 0;
}

void measure(const uint8_t* rgb, FeResult& out) {
  std::vector<int> g(kCrop * kCrop);
  double sum = 0;
  for (int i = 0; i < kCrop * kCrop; i++) {
    g[i] = (77 * rgb[3 * i] + 150 * rgb[3 * i + 1] + 29 * rgb[3 * i + 2]) >> 8;
    sum += g[i];
  }
  out.brightness = static_cast<float>(sum / g.size());
  double s = 0, s2 = 0;
  int n = 0;
  for (int y = 24; y < kCrop - 12; y++) {
    for (int x = 20; x < kCrop - 20; x++, n++) {
      const int i = y * kCrop + x;
      const double l = g[i - 1] + g[i + 1] + g[i - kCrop] + g[i + kCrop] - 4 * g[i];
      s += l;
      s2 += l * l;
    }
  }
  out.sharpness = static_cast<float>(s2 / n - (s / n) * (s / n));
}

}  // namespace

FE_API void* fe_create(const char* det_param, const uint8_t* det_bin, const char* rec_param, const uint8_t* rec_bin,
                       int32_t threads) {
  if (!det_param || !det_bin || !rec_param || !rec_bin) return nullptr;
  std::unique_ptr<Engine> e(new Engine);
  for (ncnn::Net* n : {&e->det, &e->rec}) {
    n->opt.num_threads = std::max(1, std::min(threads, 8));
    n->opt.use_vulkan_compute = false;
  }
  if (e->det.load_param_mem(det_param) || e->rec.load_param_mem(rec_param)) return nullptr;
  if (e->det.load_model(det_bin) <= 0 || e->rec.load_model(rec_bin) <= 0) return nullptr;
  return e.release();
}

FE_API void fe_destroy(void* engine) { delete static_cast<Engine*>(engine); }

FE_API int32_t fe_process(void* engine, const FeImage* image, int32_t want_embedding, FeResult* out) {
  if (!engine || !image || !out) return -1;
  std::memset(out, 0, sizeof(*out));
  if (!valid(*image)) return -2;
  Engine& e = *static_cast<Engine*>(engine);

  int w = 0, h = 0;
  to_upright_rgb(*image, e.rgb, w, h);
  e.width = w;
  e.height = h;
  std::vector<Face> faces;
  if (int err = detect(e, w, h, faces)) return err;
  out->face_count = static_cast<int32_t>(faces.size());
  if (faces.empty()) return 0;

  const Face& f = *std::max_element(faces.begin(), faces.end(),
                                    [](const Face& a, const Face& b) { return a.w * a.h < b.w * b.h; });
  out->score = f.score;
  out->x = f.x / w;
  out->y = f.y / h;
  out->w = f.w / w;
  out->h = f.h / h;
  const float ex = f.kps[2] - f.kps[0], ey = f.kps[3] - f.kps[1];
  const float eye2 = ex * ex + ey * ey;
  if (eye2 < 16.f) return 0;  // mặt quá nhỏ để nhận diện
  out->roll = std::atan2(ey, ex) * 57.29578f;
  // Hình chiếu của mũi lên đường nối hai mắt: 0,5 khi nhìn thẳng.
  const float t = ((f.kps[4] - f.kps[0]) * ex + (f.kps[5] - f.kps[1]) * ey) / eye2;
  out->yaw = std::min(std::max((t - 0.5f) * 2.f, -1.f), 1.f);

  float tm[6], inv[6];
  ncnn::get_affine_transform(f.kps, kTemplate, 5, tm);
  ncnn::invert_affine_transform(tm, inv);
  std::vector<uint8_t> crop(kCrop * kCrop * 3);
  ncnn::warpaffine_bilinear_c3(e.rgb.data(), w, h, crop.data(), kCrop, kCrop, inv);
  measure(crop.data(), *out);
  if (!want_embedding) return 0;

  ncnn::Mat in = ncnn::Mat::from_pixels(crop.data(), ncnn::Mat::PIXEL_RGB, kCrop, kCrop);
  // Model SFace không tự chuẩn hoá; thiếu bước này mọi khuôn mặt đều giống nhau tới ~0,94.
  static const float mean[3] = {127.5f, 127.5f, 127.5f};
  static const float norm_v[3] = {1 / 127.5f, 1 / 127.5f, 1 / 127.5f};
  in.substract_mean_normalize(mean, norm_v);
  ncnn::Extractor r = e.rec.create_extractor();
  ncnn::Mat emb;
  if (r.input("in0", in) || r.extract("out0", emb)) return -6;
  if (emb.total() < FE_EMBEDDING_SIZE) return -7;
  double norm = 0;
  for (int i = 0; i < FE_EMBEDDING_SIZE; i++) norm += static_cast<double>(emb[i]) * emb[i];
  norm = std::sqrt(norm);
  if (!(norm > 1e-6)) return -8;
  for (int i = 0; i < FE_EMBEDDING_SIZE; i++) out->embedding[i] = static_cast<float>(emb[i] / norm);
  out->has_embedding = 1;
  return 0;
}

FE_API int32_t fe_snapshot(void* engine, int32_t max_side, uint8_t* rgb, int32_t* width, int32_t* height) {
  if (!engine || !rgb || !width || !height || max_side < 16 || max_side > 4096) return -1;
  const Engine& e = *static_cast<Engine*>(engine);
  if (e.width <= 0 || e.height <= 0) return -2;
  const float scale = std::min(1.f, static_cast<float>(max_side) / std::max(e.width, e.height));
  *width = std::max(1, std::min(max_side, static_cast<int32_t>(std::lround(e.width * scale))));
  *height = std::max(1, std::min(max_side, static_cast<int32_t>(std::lround(e.height * scale))));
  ncnn::resize_bilinear_c3(e.rgb.data(), e.width, e.height, rgb, *width, *height);
  return 0;
}
