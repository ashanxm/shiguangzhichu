// 用户、会话、用户数据的 PostgreSQL 存储层
//   app_users      账号（用户名唯一，密码 scrypt 加盐哈希）
//   app_sessions   登录会话（token -> user_id，30 天过期）
//   app_user_state 每个账号一条 JSONB 业务数据，天然按用户隔离
import crypto from "node:crypto";
import { query } from "./db.js";

const SESSION_TTL_DAYS = 30;

// ===== 密码 =====
function hashPassword(password, salt) {
  return crypto.scryptSync(password, salt, 64).toString("hex");
}

function safeEqual(a, b) {
  const ba = Buffer.from(a, "hex");
  const bb = Buffer.from(b, "hex");
  if (ba.length !== bb.length) return false;
  return crypto.timingSafeEqual(ba, bb);
}

// 库里存 "salt:hash"，便于单列保存
function packPassword(password) {
  const salt = crypto.randomBytes(16).toString("hex");
  return salt + ":" + hashPassword(password, salt);
}

function checkPassword(password, packed) {
  const [salt, hash] = String(packed || "").split(":");
  if (!salt || !hash) return false;
  return safeEqual(hashPassword(password, salt), hash);
}

// ===== 账号 =====
export function publicUser(row) {
  if (!row) return null;
  return {
    id: row.id,
    username: row.username,
    createdAt: row.created_at ? new Date(row.created_at).toISOString() : null
  };
}

export function validateCredentials(username, password) {
  if (typeof username !== "string" || !/^[\w\u4e00-\u9fa5]{2,20}$/.test(username.trim())) {
    return "用户名需为 2-20 位中文、字母、数字或下划线";
  }
  if (typeof password !== "string" || password.length < 6 || password.length > 64) {
    return "密码长度需为 6-64 位";
  }
  return null;
}

export async function findByName(username) {
  const r = await query(
    "SELECT id, username, password_hash, created_at FROM app_users WHERE lower(username) = lower($1) LIMIT 1",
    [String(username || "").trim()]
  );
  return r.rows[0] || null;
}

export async function findById(id) {
  const r = await query(
    "SELECT id, username, created_at FROM app_users WHERE id = $1 LIMIT 1",
    [id]
  );
  return r.rows[0] || null;
}

export async function createUser(username, password) {
  const id = "u_" + crypto.randomBytes(8).toString("hex");
  try {
    const r = await query(
      `INSERT INTO app_users (id, username, password_hash)
       VALUES ($1, $2, $3)
       RETURNING id, username, created_at`,
      [id, String(username).trim(), packPassword(password)]
    );
    return r.rows[0];
  } catch (e) {
    // 23505 = unique_violation
    if (e.code === "23505") {
      const err = new Error("该用户名已被注册");
      err.code = "USERNAME_TAKEN";
      throw err;
    }
    throw e;
  }
}

export async function verifyUser(username, password) {
  const row = await findByName(username);
  if (!row) return null;
  return checkPassword(String(password), row.password_hash) ? row : null;
}

// 删除账号：外键 ON DELETE CASCADE 会一并清掉会话与数据
export async function removeUser(id) {
  await query("DELETE FROM app_users WHERE id = $1", [id]);
}

// ===== 会话 =====
export async function createSession(userId) {
  const token = crypto.randomBytes(32).toString("hex");
  await query("DELETE FROM app_sessions WHERE expires_at < now()");
  await query(
    "INSERT INTO app_sessions (token, user_id, expires_at) VALUES ($1, $2, now() + ($3 || ' days')::interval)",
    [token, userId, String(SESSION_TTL_DAYS)]
  );
  return token;
}

export async function userByToken(token) {
  if (!token) return null;
  const r = await query(
    `SELECT u.id, u.username, u.created_at
       FROM app_sessions s
       JOIN app_users u ON u.id = s.user_id
      WHERE s.token = $1 AND s.expires_at > now()
      LIMIT 1`,
    [token]
  );
  return r.rows[0] || null;
}

export async function destroySession(token) {
  if (!token) return;
  await query("DELETE FROM app_sessions WHERE token = $1", [token]);
}

// ===== 每个账号独立的数据 =====
export async function readState(userId) {
  const r = await query("SELECT state FROM app_user_state WHERE user_id = $1", [userId]);
  const state = r.rows[0] && r.rows[0].state;
  return state && typeof state === "object" ? state : {};
}

export async function writeState(userId, state) {
  const r = await query(
    `INSERT INTO app_user_state (user_id, state, updated_at)
     VALUES ($1, $2::jsonb, now())
     ON CONFLICT (user_id)
     DO UPDATE SET state = EXCLUDED.state, updated_at = now()
     RETURNING updated_at`,
    [userId, JSON.stringify(state || {})]
  );
  return { savedAt: new Date(r.rows[0].updated_at).toISOString() };
}