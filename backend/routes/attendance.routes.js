// Nhật ký điểm danh kèm ảnh. Mỗi tài khoản chỉ xem được dữ liệu của chính mình.
// Lưu tại ATTENDANCE_DIR/<userId>/<YYYY-MM-DD>/{log.jsonl, <id>.jpg}
const express = require('express');
const multer = require('multer');
const path = require('path');
const fs = require('fs/promises');
const authMiddleware = require('../middleware/auth.middleware');

const ROOT = process.env.ATTENDANCE_DIR || path.join(__dirname, '../data/attendance');
const ID = /^[A-Za-z0-9_-]{8,64}$/;
const DAY = /^\d{4}-\d{2}-\d{2}$/;

const router = express.Router();
const upload = multer({ storage: multer.memoryStorage(), limits: { fileSize: 1024 * 1024, files: 1 } });

// Ngày theo giờ Việt Nam (UTC+7)
const dayOf = (date) => new Date(date.getTime() + 7 * 3600 * 1000).toISOString().slice(0, 10);
const text = (v, max = 100) => String(v ?? '').replace(/[\x00-\x1F]/g, ' ').trim().slice(0, max);
const userDir = (req) => path.join(ROOT, String(req.userId).replace(/[^A-Za-z0-9_-]/g, '_'));

async function readDay(dir) {
  let raw;
  try {
    raw = await fs.readFile(path.join(dir, 'log.jsonl'), 'utf8');
  } catch (e) {
    if (e.code === 'ENOENT') return [];
    throw e;
  }
  return raw.split('\n').flatMap((line) => {
    try {
      return line ? [JSON.parse(line)] : [];
    } catch (_) {
      return []; // dòng ghi dở khi server tắt đột ngột
    }
  });
}

// Ghi lần lượt để hai yêu cầu trùng id không tạo hai dòng.
let queue = Promise.resolve();
function serial(task) {
  const run = queue.then(task);
  queue = run.catch(() => {});
  return run;
}

const wrap = (fn) => (req, res) =>
  fn(req, res).catch((e) => {
    console.error('❌ [Điểm danh]', e.message);
    res.status(500).json({ success: false, message: 'Không lưu được điểm danh' });
  });

router.use(authMiddleware);

function receivePhoto(req, res, next) {
  upload.single('photo')(req, res, (err) => {
    if (err) return res.status(400).json({ success: false, message: 'Ảnh không hợp lệ hoặc lớn hơn 1MB' });
    next();
  });
}

router.post('/', receivePhoto, wrap(async (req, res) => {
  const b = req.body || {};
  const time = new Date(b.timestamp);
  const method = b.method === 'face' ? 'face' : b.method === 'rfid' ? 'rfid' : null;
  if (!ID.test(b.id || '') || !method || !text(b.studentName) || Number.isNaN(time.getTime())) {
    return res.status(400).json({ success: false, message: 'Thiếu hoặc sai thông tin điểm danh' });
  }
  const photo = req.file?.buffer;
  if (photo && !(photo[0] === 0xff && photo[1] === 0xd8 && photo[2] === 0xff)) {
    return res.status(400).json({ success: false, message: 'Chỉ nhận ảnh JPEG' });
  }

  const day = dayOf(time);
  const dir = path.join(userDir(req), day);
  const record = {
    id: b.id,
    studentName: text(b.studentName),
    studentCode: text(b.studentCode, 40),
    className: text(b.className, 40),
    method,
    rfidUid: text(b.rfidUid, 40),
    score: Number.isFinite(parseFloat(b.score)) ? parseFloat(b.score) : null,
    doorOpened: b.doorOpened === 'true',
    timestamp: time.toISOString(),
    hasPhoto: Boolean(photo),
  };
  const created = await serial(async () => {
    await fs.mkdir(dir, { recursive: true });
    if ((await readDay(dir)).some((r) => r.id === record.id)) return false;
    if (photo) await fs.writeFile(path.join(dir, `${record.id}.jpg`), photo);
    await fs.appendFile(path.join(dir, 'log.jsonl'), JSON.stringify(record) + '\n');
    return true;
  });
  if (created) {
    console.log(`📸 [Điểm danh] ${record.studentName} (${record.studentCode || '-'}) ${method === 'face' ? 'khuôn mặt' : 'thẻ'}`
      + ` lúc ${record.timestamp}, cửa ${record.doorOpened ? 'mở' : 'không mở'}, ${photo ? `ảnh ${photo.length} byte` : 'không ảnh'}`);
  }
  return res.status(created ? 201 : 200).json({ success: true, data: { id: record.id, day } });
}));

// GET /?day=YYYY-MM-DD (mặc định hôm nay)
router.get('/', wrap(async (req, res) => {
  const day = req.query.day || dayOf(new Date());
  if (!DAY.test(day)) return res.status(400).json({ success: false, message: 'Ngày không hợp lệ' });
  const records = await readDay(path.join(userDir(req), day));
  return res.json({ success: true, data: { day, records: records.reverse() } });
}));

router.get('/:day/:id/photo', wrap(async (req, res) => {
  const { day, id } = req.params;
  if (!DAY.test(day) || !ID.test(id)) return res.status(400).json({ success: false, message: 'Yêu cầu không hợp lệ' });
  try {
    const photo = await fs.readFile(path.join(userDir(req), day, `${id}.jpg`));
    res.set({ 'Content-Type': 'image/jpeg', 'Cache-Control': 'private, max-age=86400' });
    return res.send(photo);
  } catch (e) {
    if (e.code === 'ENOENT') return res.status(404).json({ success: false, message: 'Không có ảnh' });
    throw e;
  }
}));

module.exports = router;
