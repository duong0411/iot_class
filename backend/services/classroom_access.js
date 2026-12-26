// Phân quyền lớp học: tài khoản trong ADMIN_EMAILS thấy tất cả, tài khoản khác là phụ huynh.
const User = require('../models/user.model');

const adminEmails = () =>
  (process.env.ADMIN_EMAILS || '').split(',').map((e) => e.trim().toLowerCase()).filter(Boolean);

// null khi tài khoản không còn tồn tại hoặc đã bị khoá.
async function getAccess(userId) {
  const user = await User.findById(userId);
  if (!user || user.isActive === false) return null;
  const email = String(user.email || '').toLowerCase();
  return { email, isAdmin: adminEmails().includes(email) };
}

// Dữ liệu lớp nằm trong thư mục của admin đầu tiên; các admin khác dùng chung.
let ownerId = null;
async function classroomOwnerId() {
  if (ownerId) return ownerId;
  const [first] = adminEmails();
  const owner = first && (await User.findOne({ email: first }));
  if (!owner) throw new Error('Chưa cấu hình ADMIN_EMAILS hoặc tài khoản admin chưa tồn tại');
  ownerId = String(owner._id);
  return ownerId;
}

module.exports = { getAccess, classroomOwnerId };
