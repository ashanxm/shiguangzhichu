// 账号与数据接口（浏览器直连 Neon 版）
// 与之前的 /api/auth/*、/api/state 接口语义一致，但不再经过服务器：
//   注册 / 登录 / 退出 / 注销 / 读取与保存当前账号数据，全部由浏览器直接发 SQL 到 Neon。
// 安全说明：连接串保存在本机 localStorage（仅用于课程演示），不写入代码仓库。
import { sql, getDbUrl, setDbUrl, hasDbUrl } from "./neonClient.js";

const TOKEN_KEY = "sgzc:token";
const GUEST_KEY = "sgzc:guest";
const SESSION_TTL_DAYS = 30;
const PBKDF2_ITER = 100000;

let token = "";
try {
  token = localStorage.getItem(TOKEN_KEY) || "";
} catch (e) {
  token = "";
}

// ===== 密码（WebCrypto PBKDF2-SHA256）=====
const enc = new TextEncoder();
const toHex = (buf) => [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");

async function pbkdf2(password, saltHex, iterations) {
  const key = await crypto.subtle.importKey("raw", enc.encode(password), "PBKDF2", false, ["deriveBits"]);
  const salt = new Uint8Array(saltHex.match(/.{2}/g).map((h) => parseInt(h, 16)));
  const bits = await crypto.subtle.deriveBits({ name: "PBKDF2", salt, iterations, hash: "SHA-256" }, key, 256);
  return toHex(bits);
}

const randomHex = (bytes) => toHex(crypto.getRandomValues(new Uint8Array(bytes)));

async function packPassword(password) {
  const salt = randomHex(16);
  return `pbkdf2$${PBKDF2_ITER}$${salt}$${await pbkdf2(password, salt, PBKDF2_ITER)}`;
}

async function checkPassword(password, packed) {
  const [algo, iter, salt, hash] = String(packed || "").split("$");
  if (algo !== "pbkdf2" || !salt || !hash) return false;
  const got = await pbkdf2(password, salt, parseInt(iter, 10) || PBKDF2_ITER);
  if (got.length !== hash.length) return false;
  let diff = 0;
  for (let i = 0; i < got.length; i++) diff |= got.charCodeAt(i) ^ hash.charCodeAt(i);
  return diff === 0;
}

// ===== 建表（首次调用时执行一次）=====
const SCHEMA = [
  `CREATE TABLE IF NOT EXISTS app_users (
     id TEXT PRIMARY KEY,
     username TEXT NOT NULL,
     password_hash TEXT NOT NULL,
     created_at TIMESTAMPTZ NOT NULL DEFAULT now()
   )`,
  `CREATE UNIQUE INDEX IF NOT EXISTS app_users_username_key ON app_users (lower(username))`,
  `CREATE TABLE IF NOT EXISTS app_sessions (
     token TEXT PRIMARY KEY,
     user_id TEXT NOT NULL REFERENCES app_users(id) ON DELETE CASCADE,
     expires_at TIMESTAMPTZ NOT NULL,
     created_at TIMESTAMPTZ NOT NULL DEFAULT now()
   )`,
  `CREATE INDEX IF NOT EXISTS app_sessions_user_idx ON app_sessions (user_id)`,
  `CREATE TABLE IF NOT EXISTS app_user_state (
     user_id TEXT PRIMARY KEY REFERENCES app_users(id) ON DELETE CASCADE,
     state JSONB NOT NULL DEFAULT '{}'::jsonb,
     updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
   )`
];

let schemaReady = false;
async function ensureSchema() {
  if (schemaReady) return;
  for (const stmt of SCHEMA) await sql(stmt);
  schemaReady = true;
}

// ===== 内部查询 =====
const publicUser = (row) =>
  row
    ? { id: row.id, username: row.username, createdAt: row.created_at ? new Date(row.created_at).toISOString() : null }
    : null;

function validateCredentials(username, password) {
  if (typeof username !== "string" || !/^[\w\u4e00-\u9fa5]{2,20}$/.test(username.trim())) {
    return "用户名需为 2-20 位中文、字母、数字或下划线";
  }
  if (typeof password !== "string" || password.length < 6 || password.length > 64) {
    return "密码长度需为 6-64 位";
  }
  return null;
}

async function findByName(username) {
  const r = await sql(
    "SELECT id, username, password_hash, created_at FROM app_users WHERE lower(username) = lower($1) LIMIT 1",
    [String(username || "").trim()]
  );
  return r.rows[0] || null;
}

async function createUser(username, password) {
  const id = "u_" + randomHex(8);
  try {
    const r = await sql(
      "INSERT INTO app_users (id, username, password_hash) VALUES ($1, $2, $3) RETURNING id, username, created_at",
      [id, String(username).trim(), await packPassword(password)]
    );
    return r.rows[0];
  } catch (e) {
    if (e.code === "23505") {
      const err = new Error("该用户名已被注册");
      err.code = "USERNAME_TAKEN";
      throw err;
    }
    throw e;
  }
}

async function createSession(userId) {
  const t = randomHex(32);
  await sql("DELETE FROM app_sessions WHERE expires_at < now()");
  await sql(
    "INSERT INTO app_sessions (token, user_id, expires_at) VALUES ($1, $2, now() + make_interval(days => $3))",
    [t, userId, SESSION_TTL_DAYS]
  );
  return t;
}

async function userByToken(t) {
  if (!t) return null;
  const r = await sql(
    `SELECT u.id, u.username, u.created_at
       FROM app_sessions s JOIN app_users u ON u.id = s.user_id
      WHERE s.token = $1 AND s.expires_at > now() LIMIT 1`,
    [t]
  );
  return r.rows[0] || null;
}

async function readState(userId) {
  const r = await sql("SELECT state FROM app_user_state WHERE user_id = $1", [userId]);
  const state = r.rows[0] && r.rows[0].state;
  return state && typeof state === "object" ? state : {};
}

async function writeState(userId, state) {
  const r = await sql(
    `INSERT INTO app_user_state (user_id, state, updated_at) VALUES ($1, $2::jsonb, now())
     ON CONFLICT (user_id) DO UPDATE SET state = EXCLUDED.state, updated_at = now()
     RETURNING updated_at`,
    [userId, JSON.stringify(state || {})]
  );
  return { savedAt: r.rows[0] ? new Date(r.rows[0].updated_at).toISOString() : new Date().toISOString() };
}

// ===== 对外接口（与旧版保持一致）=====
export const authService = {
  getToken: () => token,
  hasToken: () => !!token,

  // 数据库连接串（浏览器直连用）
  hasDb: hasDbUrl,
  getDbUrl,
  setDbUrl,

  isGuest: () => {
    try {
      return localStorage.getItem(GUEST_KEY) === "1";
    } catch (e) {
      return false;
    }
  },
  setGuest(on) {
    try {
      if (on) localStorage.setItem(GUEST_KEY, "1");
      else localStorage.removeItem(GUEST_KEY);
    } catch (e) {
      /* 隐私模式下忽略 */
    }
  },

  setToken(t) {
    token = t || "";
    try {
      localStorage.setItem(TOKEN_KEY, token);
    } catch (e) {
      /* 隐私模式下忽略 */
    }
  },
  clearToken() {
    token = "";
    try {
      localStorage.removeItem(TOKEN_KEY);
    } catch (e) {
      /* 隐私模式下忽略 */
    }
  },

  async register(username, password) {
    const invalid = validateCredentials(username, password);
    if (invalid) {
      const err = new Error(invalid);
      err.code = "INVALID_INPUT";
      throw err;
    }
    await ensureSchema();
    if (await findByName(username)) {
      const err = new Error("该用户名已被注册");
      err.code = "USERNAME_TAKEN";
      throw err;
    }
    const user = await createUser(username, password);
    const t = await createSession(user.id);
    await writeState(user.id, {});
    this.setToken(t);
    this.setGuest(false);
    return publicUser(user);
  },

  async login(username, password) {
    await ensureSchema();
    const row = await findByName(username);
    if (!row || !(await checkPassword(password, row.password_hash))) {
      const err = new Error("用户名或密码不正确");
      err.code = "BAD_CREDENTIALS";
      throw err;
    }
    const t = await createSession(row.id);
    this.setToken(t);
    this.setGuest(false);
    return publicUser(row);
  },

  async me() {
    await ensureSchema();
    const user = await userByToken(token);
    if (!user) {
      const err = new Error("登录已失效，请重新登录");
      err.code = "UNAUTHORIZED";
      throw err;
    }
    return publicUser(user);
  },

  async logout() {
    try {
      if (token) await sql("DELETE FROM app_sessions WHERE token = $1", [token]);
    } catch (e) {
      /* token 已失效时也继续本地清理 */
    }
    this.clearToken();
  },

  async deleteAccount() {
    const user = await userByToken(token);
    if (user) await sql("DELETE FROM app_users WHERE id = $1", [user.id]);
    this.clearToken();
  },

  async fetchState() {
    const user = await userByToken(token);
    if (!user) {
      const err = new Error("登录已失效，请重新登录");
      err.code = "UNAUTHORIZED";
      throw err;
    }
    return readState(user.id);
  },

  async saveState(state) {
    const user = await userByToken(token);
    if (!user) {
      const err = new Error("登录已失效，请重新登录");
      err.code = "UNAUTHORIZED";
      throw err;
    }
    return writeState(user.id, state);
  }
};