// node test_attendance.js — kiểm tra API điểm danh, không cần MQTT/MongoDB.
const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');

process.env.JWT_SECRET = 'test';
process.env.ATTENDANCE_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'att-'));
const app = require('express')();
app.use('/a', require('./routes/attendance.routes'));
const token = (id) => ({ Authorization: `Bearer ${require('jsonwebtoken').sign({ id }, 'test')}` });

const server = app.listen(0, async () => {
  const url = `http://localhost:${server.address().port}/a`;
  const jpg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff]), Buffer.alloc(500)]);
  const send = (extra = {}, photo = jpg, headers = token('u1')) => {
    const f = new FormData();
    const fields = { id: 'abc12345', studentName: 'Nguyễn Văn A', method: 'face', doorOpened: 'true', timestamp: '2026-01-01T18:00:00Z', ...extra };
    Object.entries(fields).forEach(([k, v]) => f.append(k, v));
    if (photo) f.append('photo', new Blob([photo]), 'p.jpg');
    return fetch(url, { method: 'POST', body: f, headers });
  };
  try {
    assert.equal((await send({}, jpg, {})).status, 401);
    const both = await Promise.all([send(), send()]);
    assert.deepEqual(both.map((r) => r.status).sort(), [200, 201]); // gửi lại không tạo bản trùng
    assert.equal((await send({ id: '../../etc' })).status, 400);
    assert.equal((await send({ id: 'notjpeg12' }, Buffer.from('<html>'))).status, 400);
    assert.equal((await send({ id: 'toolarge1' }, Buffer.concat([jpg, Buffer.alloc(1100000)]))).status, 400);
    const day = '2026-01-02'; // 18:00 UTC = 01:00 hôm sau ở Việt Nam
    const list = await (await fetch(`${url}?day=${day}`, { headers: token('u1') })).json();
    assert.equal(list.data.records.length, 1);
    assert.equal(list.data.records[0].studentName, 'Nguyễn Văn A');
    const photo = await fetch(`${url}/${day}/abc12345/photo`, { headers: token('u1') });
    assert.equal((await photo.arrayBuffer()).byteLength, jpg.length);
    assert.equal((await fetch(`${url}/${day}/abc12345/photo`, { headers: token('u2') })).status, 404);
    assert.equal((await (await fetch(`${url}?day=${day}`, { headers: token('u2') })).json()).data.records.length, 0);
    console.log('OK: API điểm danh');
  } catch (e) {
    console.error(e);
    process.exitCode = 1;
  } finally {
    server.close();
    fs.rmSync(process.env.ATTENDANCE_DIR, { recursive: true, force: true });
  }
});
