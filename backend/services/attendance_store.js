// Lưu danh sách học sinh và lịch sử điểm danh của lớp trên đĩa:
//   <ROOT>/<adminId>/students.json
//   <ROOT>/<adminId>/<YYYY-MM-DD>/{log.jsonl, <id>.jpg}
const path = require('path');
const fs = require('fs/promises');
const crypto = require('crypto');
const { classroomOwnerId } = require('./classroom_access');

const ROOT = process.env.ATTENDANCE_DIR || path.join(__dirname, '../data/attendance');
const DAY = /^\d{4}-\d{2}-\d{2}$/;
const MAX_RECORDS = 2000;

// Ngày theo giờ Việt Nam (UTC+7)
const dayOf = (date) => new Date(date.getTime() + 7 * 3600 * 1000).toISOString().slice(0, 10);
const normalizeUid = (v) => String(v ?? '').replace(/[\s:-]/g, '').toUpperCase().slice(0, 40);

const root = async () => path.join(ROOT, (await classroomOwnerId()).replace(/[^A-Za-z0-9_-]/g, '_'));

// Ghi lần lượt để các yêu cầu đồng thời không ghi đè nhau.
let queue = Promise.resolve();
function serial(task) {
  const run = queue.then(task);
  queue = run.catch(() => {});
  return run;
}

async function readOr(file, fallback) {
  try {
    return await fs.readFile(file, 'utf8');
  } catch (e) {
    if (e.code === 'ENOENT') return fallback;
    throw e;
  }
}

// ── Học sinh ──
const listStudents = async () => JSON.parse(await readOr(path.join(await root(), 'students.json'), '[]'));

async function writeStudents(list) {
  const dir = await root();
  await fs.mkdir(dir, { recursive: true });
  const tmp = path.join(dir, 'students.json.tmp');
  await fs.writeFile(tmp, JSON.stringify(list));
  await fs.rename(tmp, path.join(dir, 'students.json'));
}

// Trả về { conflict } nếu thẻ đã thuộc học sinh khác.
const saveStudent = (student) => serial(async () => {
  const list = await listStudents();
  const conflict = student.rfidUid && list.find((s) => s.id !== student.id && s.rfidUid === student.rfidUid);
  if (conflict) return { conflict };
  const i = list.findIndex((s) => s.id === student.id);
  if (i < 0) list.push(student);
  else list[i] = student;
  await writeStudents(list);
  return {};
});

const deleteStudent = (id) => serial(async () => {
  const list = await listStudents();
  if (list.some((s) => s.id === id)) await writeStudents(list.filter((s) => s.id !== id));
});

// ── Lịch sử ──
async function readDay(day) {
  const raw = await readOr(path.join(await root(), day, 'log.jsonl'), '');
  return raw.split('\n').flatMap((line) => {
    try {
      return line ? [JSON.parse(line)] : [];
    } catch (_) {
      return []; // dòng ghi dở khi server tắt đột ngột
    }
  });
}

// Backend và nhiều điện thoại cùng nghe đầu đọc sẽ cùng báo một lượt quẹt thẻ: chỉ giữ một.
const sameCardScan = (a, b) =>
  a.method === 'rfid' && b.method === 'rfid' && a.rfidUid !== '' && a.rfidUid === b.rfidUid
  && Math.abs(Date.parse(a.timestamp) - Date.parse(b.timestamp)) < 10000;

// Trả về false nếu lượt này đã có.
const addRecord = (record, photo) => serial(async () => {
  const day = dayOf(new Date(record.timestamp));
  const dir = path.join(await root(), day);
  await fs.mkdir(dir, { recursive: true });
  if ((await readDay(day)).some((r) => r.id === record.id || sameCardScan(r, record))) return false;
  if (photo) await fs.writeFile(path.join(dir, `${record.id}.jpg`), photo);
  await fs.appendFile(path.join(dir, 'log.jsonl'), JSON.stringify(record) + '\n');
  return true;
});

// Các lượt từ ngày `since`, mới nhất trước; `allow` lọc theo quyền trước khi giới hạn số lượng.
async function listSince(since, allow) {
  const names = await fs.readdir(await root()).catch((e) => {
    if (e.code === 'ENOENT') return [];
    throw e;
  });
  const records = [];
  for (const d of names.filter((n) => DAY.test(n) && n >= since).sort().reverse()) {
    records.push(...(await readDay(d)).filter(allow));
    if (records.length >= MAX_RECORDS) break;
  }
  return records.sort((a, b) => b.timestamp.localeCompare(a.timestamp)).slice(0, MAX_RECORDS);
}

const readPhoto = async (day, id) => fs.readFile(path.join(await root(), day, `${id}.jpg`));

// Lượt quẹt thẻ do mạch báo qua MQTT, để vẫn có lịch sử khi không điện thoại nào mở app.
async function recordCardScan(uid, now = new Date()) {
  const rfidUid = normalizeUid(uid);
  const student = rfidUid && (await listStudents()).find((s) => s.rfidUid === rfidUid);
  if (!student) return false;
  return addRecord({
    id: `card_${crypto.randomUUID()}`,
    studentId: student.id,
    studentName: student.name,
    studentCode: student.studentCode,
    className: student.className,
    method: 'rfid',
    rfidUid,
    score: null,
    doorOpened: true, // mạch luôn mở cửa khi đọc được thẻ
    timestamp: now.toISOString(),
    hasPhoto: false,
  });
}

const RFID_TOPIC = /^tele\/classroom(_02)?_rfid\/status$/i;
function listenToReader(client) {
  client.on('message', (topic, payload, packet) => {
    if (!RFID_TOPIC.test(topic) || packet?.retain) return;
    let uid;
    try {
      uid = JSON.parse(payload.toString()).uid;
    } catch (_) {
      return;
    }
    recordCardScan(uid).catch((e) => console.error('❌ [Điểm danh thẻ]', e.message));
  });
}

module.exports = {
  DAY, dayOf, normalizeUid, listStudents, saveStudent, deleteStudent,
  addRecord, readDay, listSince, readPhoto, recordCardScan, listenToReader,
};
