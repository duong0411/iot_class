// Điểm danh lớp học.
// Admin (ADMIN_EMAILS): quản lý học sinh, gửi điểm danh, xem tất cả.
// Tài khoản khác là phụ huynh: chỉ xem lịch sử của học sinh có email phụ huynh trùng tài khoản.
const express = require('express');
const multer = require('multer');
const authMiddleware = require('../middleware/auth.middleware');
const { getAccess } = require('../services/classroom_access');
const store = require('../services/attendance_store');

const ID = /^[A-Za-z0-9_-]{1,64}$/;
const LOG_ID = /^[A-Za-z0-9_-]{8,64}$/;
const EMAIL = /^[^\s@,;]+@[^\s@,;]+\.[^\s@,;]+$/;

const router = express.Router();
const upload = multer({ storage: multer.memoryStorage(), limits: { fileSize: 1024 * 1024, files: 1 } });
const text = (v, max = 100) => String(v ?? '').replace(/[\x00-\x1F]/g, ' ').trim().slice(0, max);
const fail = (res, code, message) => res.status(code).json({ success: false, message });

const wrap = (fn) => (req, res, next) =>
  fn(req, res, next).catch((e) => {
    console.error('❌ [Điểm danh]', e.message);
    fail(res, 500, 'Máy chủ đang gặp lỗi, vui lòng thử lại');
  });

router.use(authMiddleware);
router.use(wrap(async (req, res, next) => {
  req.access = await getAccess(req.userId);
  if (!req.access) return fail(res, 401, 'Tài khoản không còn hiệu lực');
  next();
}));

const adminOnly = (req, res, next) =>
  (req.access.isAdmin ? next() : fail(res, 403, 'Chỉ tài khoản quản lý được dùng chức năng này'));

const childrenOf = async (access) =>
  (await store.listStudents()).filter((s) => (s.parentEmails || []).includes(access.email));

// Hàm kiểm tra tài khoản có được xem một lượt điểm danh hay không.
async function viewer(access) {
  if (access.isAdmin) return () => true;
  const ids = new Set((await childrenOf(access)).map((s) => s.id));
  return (r) => Boolean(r.studentId) && ids.has(r.studentId);
}

router.get('/me', wrap(async (req, res) => {
  const { isAdmin } = req.access;
  const children = isAdmin ? [] : await childrenOf(req.access);
  res.json({
    success: true,
    data: {
      role: isAdmin ? 'admin' : 'parent',
      children: children.map(({ id, name, studentCode, className }) => ({ id, name, studentCode, className })),
    },
  });
}));

// ── Học sinh (admin) ──
router.get('/students', adminOnly, wrap(async (req, res) => {
  res.json({ success: true, data: { students: await store.listStudents() } });
}));

router.put('/students/:id', adminOnly, wrap(async (req, res) => {
  const b = req.body || {};
  const emails = Array.isArray(b.parentEmails) ? b.parentEmails.map((e) => String(e).trim().toLowerCase()).filter(Boolean) : [];
  if (!ID.test(req.params.id) || !text(b.name) || emails.length > 6 || !emails.every((e) => e.length <= 120 && EMAIL.test(e))) {
    return fail(res, 400, 'Thông tin học sinh chưa đúng');
  }
  const { conflict } = await store.saveStudent({
    id: req.params.id,
    name: text(b.name),
    studentCode: text(b.studentCode, 40),
    className: text(b.className, 40),
    rfidUid: store.normalizeUid(b.rfidUid),
    parentEmails: [...new Set(emails)],
  });
  if (conflict) {
    return res.status(409).json({ success: false, message: `Thẻ này đã đăng ký cho ${conflict.name}`, data: { student: conflict } });
  }
  return res.json({ success: true });
}));

router.delete('/students/:id', adminOnly, wrap(async (req, res) => {
  await store.deleteStudent(req.params.id);
  res.json({ success: true });
}));

// ── Lịch sử ──
function receivePhoto(req, res, next) {
  upload.single('photo')(req, res, (err) => (err ? fail(res, 400, 'Ảnh không hợp lệ hoặc lớn hơn 1MB') : next()));
}

router.post('/', adminOnly, receivePhoto, wrap(async (req, res) => {
  const b = req.body || {};
  const time = new Date(b.timestamp);
  const method = b.method === 'face' ? 'face' : b.method === 'rfid' ? 'rfid' : null;
  if (!LOG_ID.test(b.id || '') || !method || !text(b.studentName) || Number.isNaN(time.getTime())) {
    return fail(res, 400, 'Thiếu hoặc sai thông tin điểm danh');
  }
  const photo = req.file?.buffer;
  if (photo && !(photo[0] === 0xff && photo[1] === 0xd8 && photo[2] === 0xff)) return fail(res, 400, 'Chỉ nhận ảnh JPEG');

  const rfidUid = store.normalizeUid(b.rfidUid);
  // Phiên bản app cũ không gửi studentId: tìm theo thẻ.
  const studentId = ID.test(b.studentId || '')
    ? b.studentId
    : (rfidUid && (await store.listStudents()).find((s) => s.rfidUid === rfidUid)?.id) || '';
  const record = {
    id: b.id,
    studentId,
    studentName: text(b.studentName),
    studentCode: text(b.studentCode, 40),
    className: text(b.className, 40),
    method,
    rfidUid,
    score: Number.isFinite(parseFloat(b.score)) ? parseFloat(b.score) : null,
    doorOpened: b.doorOpened === 'true',
    timestamp: time.toISOString(),
    hasPhoto: Boolean(photo),
  };
  const created = await store.addRecord(record, photo);
  return res.status(created ? 201 : 200).json({ success: true, data: { id: record.id, day: store.dayOf(time) } });
}));

// GET /?since=YYYY-MM-DD: mọi lượt được phép xem từ ngày đó, mới nhất trước. Mặc định hôm nay.
router.get('/', wrap(async (req, res) => {
  const since = req.query.since ?? store.dayOf(new Date());
  if (typeof since !== 'string' || !store.DAY.test(since)) return fail(res, 400, 'Ngày không hợp lệ');
  return res.json({ success: true, data: { records: await store.listSince(since, await viewer(req.access)) } });
}));

router.get('/:day/:id/photo', wrap(async (req, res) => {
  const { day, id } = req.params;
  if (!store.DAY.test(day) || !LOG_ID.test(id)) return fail(res, 400, 'Yêu cầu không hợp lệ');
  const record = (await store.readDay(day)).find((r) => r.id === id);
  // Không phân biệt "không có" và "không được xem" để không lộ lượt của học sinh khác.
  if (!record?.hasPhoto || !(await viewer(req.access))(record)) return fail(res, 404, 'Không có ảnh');
  const photo = await store.readPhoto(day, id);
  res.set({ 'Content-Type': 'image/jpeg', 'Cache-Control': 'private, max-age=86400' });
  return res.send(photo);
}));

module.exports = router;
