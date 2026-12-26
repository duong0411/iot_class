// node test_attendance.js — kiểm tra API điểm danh và phân quyền, không cần MQTT/MongoDB.
const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');

process.env.JWT_SECRET = 'test';
process.env.ADMIN_EMAILS = 'Admin@x.vn';
process.env.ATTENDANCE_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'att-'));

const users = { adm: 'admin@x.vn', ma: 'me.an@x.vn', mb: 'me.binh@x.vn', la: 'nguoi.la@x.vn', khoa: 'khoa@x.vn' };
const User = require('./models/user.model');
const make = (id) => (users[id] ? { _id: id, email: users[id], isActive: id !== 'khoa' } : null);
User.findById = async (id) => make(id);
User.findOne = async ({ email }) => make(Object.keys(users).find((k) => users[k] === email));

const store = require('./services/attendance_store');
const app = require('express')();
app.use(require('express').json());
app.use('/a', require('./routes/attendance.routes'));
const auth = (id) => ({ Authorization: `Bearer ${require('jsonwebtoken').sign({ id }, 'test')}` });

const server = app.listen(0, async () => {
  const url = `http://localhost:${server.address().port}/a`;
  const jpg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff]), Buffer.alloc(500)]);
  const get = async (p, who) => {
    const r = await fetch(url + p, { headers: who ? auth(who) : {} });
    return { status: r.status, data: r.headers.get('content-type')?.includes('json') ? (await r.json()).data : await r.arrayBuffer() };
  };
  const put = (id, body, who = 'adm') => fetch(`${url}/students/${id}`, {
    method: 'PUT', headers: { ...auth(who), 'Content-Type': 'application/json' }, body: JSON.stringify(body),
  });
  const send = (extra = {}, photo = jpg, who = 'adm') => {
    const f = new FormData();
    const fields = { id: 'an_face_1', studentId: 's1', studentName: 'An', method: 'face', doorOpened: 'true', timestamp: '2026-01-01T18:00:00Z', ...extra };
    Object.entries(fields).forEach(([k, v]) => f.append(k, v));
    if (photo) f.append('photo', new Blob([photo]), 'p.jpg');
    return fetch(url, { method: 'POST', body: f, headers: who ? auth(who) : {} });
  };
  const ids = async (who, since = '2026-01-01') => (await get(`/?since=${since}`, who)).data.records.map((r) => r.id);
  try {
    // Vai trò
    assert.equal((await get('/me')).status, 401);
    assert.equal((await get('/me', 'khoa')).status, 401);
    assert.equal((await get('/me', 'da_xoa')).status, 401);
    assert.equal((await get('/me', 'adm')).data.role, 'admin');

    // Học sinh: chỉ admin sửa và xem danh sách
    assert.equal((await put('s1', { name: 'An', rfidUid: 'aa:01', parentEmails: [' Me.An@x.vn '] })).status, 200);
    assert.equal((await put('s2', { name: 'Bình', rfidUid: 'BB02', parentEmails: ['me.binh@x.vn'] })).status, 200);
    assert.equal((await put('s3', { name: 'Chi', rfidUid: 'AA01' })).status, 409);
    assert.equal((await put('s3', { name: 'Chi', parentEmails: ['khong-phai-email'] })).status, 400);
    assert.equal((await put('s1', { name: 'An', parentEmails: ['me.binh@x.vn'] }, 'mb')).status, 403);
    assert.equal((await get('/students', 'ma')).status, 403);
    assert.equal((await fetch(`${url}/students/s2`, { method: 'DELETE', headers: auth('ma') })).status, 403);
    assert.equal((await get('/students', 'adm')).data.students.length, 2);
    assert.deepEqual((await get('/me', 'ma')).data, { role: 'parent', children: [{ id: 's1', name: 'An', studentCode: '', className: '' }] });
    assert.deepEqual((await get('/me', 'la')).data.children, []);

    // Gửi điểm danh
    assert.equal((await send({}, jpg, null)).status, 401);
    assert.equal((await send({}, jpg, 'ma')).status, 403);
    const both = await Promise.all([send(), send()]);
    assert.deepEqual(both.map((r) => r.status).sort(), [200, 201]); // gửi lại không tạo bản trùng
    assert.equal((await send({ id: '../../etc' })).status, 400);
    assert.equal((await send({ id: 'notjpeg12' }, Buffer.from('<html>'))).status, 400);
    assert.equal((await send({ id: 'toolarge1' }, Buffer.concat([jpg, Buffer.alloc(1100000)]))).status, 400);
    assert.equal((await send({ id: 'binh_face', studentId: 's2', studentName: 'Bình', timestamp: '2026-01-02T01:00:00Z' })).status, 201);

    // Quẹt thẻ do backend tự ghi, điện thoại admin gửi trùng; thẻ lạ bỏ qua
    assert.equal(await store.recordCardScan('AA 01', new Date('2026-01-03T01:00:00Z')), true);
    assert.equal(await store.recordCardScan('FFFF'), false);
    assert.equal((await send({ id: 'phone_dup', method: 'rfid', rfidUid: 'AA01', timestamp: '2026-01-03T01:00:02Z' }, null)).status, 200);
    // App cũ không gửi studentId
    assert.equal((await send({ id: 'old_app_1', studentId: '', method: 'rfid', rfidUid: 'AA01', timestamp: '2026-01-03T02:00:00Z' }, null)).status, 201);
    assert.equal((await send({ id: 'unknown_1', studentId: '', timestamp: '2026-01-03T03:00:00Z' })).status, 201);

    // Ai thấy gì
    assert.equal((await ids('adm')).length, 5);
    const an = await ids('ma');
    assert.equal(an.length, 3);
    assert.ok(an[0] === 'old_app_1' && an[1].startsWith('card_') && an[2] === 'an_face_1');
    assert.deepEqual(await ids('mb'), ['binh_face']);
    assert.deepEqual(await ids('la'), []);
    assert.equal((await ids('ma', '2026-01-03')).length, 2);
    assert.equal((await get('/?since=../..', 'ma')).status, 400);

    // Ảnh: 18:00 UTC = 01:00 hôm sau ở Việt Nam
    assert.equal((await get('/2026-01-02/an_face_1/photo', 'ma')).data.byteLength, jpg.length);
    assert.equal((await get('/2026-01-02/an_face_1/photo', 'adm')).status, 200);
    assert.equal((await get('/2026-01-02/an_face_1/photo', 'mb')).status, 404);
    assert.equal((await get('/2026-01-02/binh_face/photo', 'ma')).status, 404);

    // Gỡ phụ huynh thì mất quyền ngay
    await put('s1', { name: 'An', rfidUid: 'AA01', parentEmails: [] });
    assert.deepEqual(await ids('ma'), []);
    assert.equal((await get('/2026-01-02/an_face_1/photo', 'ma')).status, 404);
    console.log('OK: API điểm danh và phân quyền');
  } catch (e) {
    console.error(e);
    process.exitCode = 1;
  } finally {
    server.close();
    fs.rmSync(process.env.ATTENDANCE_DIR, { recursive: true, force: true });
  }
});
