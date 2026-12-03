// 食光智厨 · Cloudflare Workers 版本后端（零服务器成本）
// 与本地 Node 版（server/index.js + auth.js + userStore.js）接口完全一致：
//   POST /api/auth/register | login | logout
//   GET  /api/auth/me        DELETE /api/auth/account
//   GET/PUT /api/state        GET /api/health
//   *    /api/glm/*          转发智谱接口（Key 只在 Worker 环境变量里）
// 与 Node 版的差异：
//   1) 数据库走 Neon 的 HTTP 驱动（Workers 不支持 TCP，故不用 pg）
//   2) 密码哈希改用 WebCrypto PBKDF2-SHA256（Workers 没有 node:scrypt）
//   3) 静态资源由 Workers Assets 托管
import { neon } from "@neondatabase/serverless";

const SESSION_TTL_DAYS = 30;
const PBKDF2_ITER = 30000; // 受 Workers 免费版 CPU 限制，取值兼顾安全与耗时

// ===== 基础工具 =====
const enc = new TextEncoder();

function json(status, obj) {
  return new Response(JSON.stringify(obj), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8" }
  });
}

const fail = (status, code, message) => json(status, { ok: false, code, message });

function toHex(buf) {
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

async function pbkdf2(password, saltHex, iterations) {
  const key = await crypto.subtle.importKey("raw", enc.encode(password), "PBKDF2", false, ["deriveBits"]);
  const salt = new Uint8Array(saltHex.match(/.{2}/g).map((h) => parseInt(h, 16)));
  const bits = await crypto.subtle.deriveBits({ name: "PBKDF2", salt, iterations, hash: "SHA-256" }, key, 256);
  return toHex(bits);
}

function randomHex(bytes) {
  return toHex(crypto.getRandomValues(new Uint8Array(bytes)));
}

async function packPassword(password) {
  const salt = randomHex(16);
  return `pbkdf2$${PBKDF2_ITER}$${salt}$${await pbkdf2(password, salt, PBKDF2_ITER)}`;
}

async function checkPassword(password, packed) {
  const [algo, iter, salt, hash] = String(packed || "").split("$");
  if (algo !== "pbkdf2" || !salt || !hash) return false;
  const got = await pbkdf2(password, salt, parseInt(iter, 10) || PBKDF2_ITER);
  if (got.length !== hash.length) return false;
  // 定长比较，避免明显的时间差
  let diff = 0;
  for (let i = 0; i < got.length; i++) diff |= got.charCodeAt(i) ^ hash.charCodeAt(i);
  return diff === 0;
}

// ===== 数据库 =====
let sqlClient = null;
function db(envStr) {
  if (!sqlClient) sqlClient = neon(envStr);
  return sqlClient;
}

const SCHEMA_STATEMENTS = [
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
async function ensureSchema(sql) {
  if (schemaReady) return;
  for (const stmt of SCHEMA_STATEMENTS) await sql(stmt);
  schemaReady = true;
}

// ===== 账号 =====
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

async function findByName(sql, username) {
  const rows = await sql`SELECT id, username, password_hash, created_at FROM app_users
    WHERE lower(username) = lower(${String(username || "").trim()}) LIMIT 1`;
  return rows[0] || null;
}

async function createUser(sql, username, password) {
  const id = "u_" + randomHex(8);
  try {
    const rows = await sql`INSERT INTO app_users (id, username, password_hash)
      VALUES (${id}, ${String(username).trim()}, ${await packPassword(password)})
      RETURNING id, username, created_at`;
    return rows[0];
  } catch (e) {
    if (e.code === "23505") {
      const err = new Error("该用户名已被注册");
      err.code = "USERNAME_TAKEN";
      throw err;
    }
    throw e;
  }
}

async function verifyUser(sql, username, password) {
  const row = await findByName(sql, username);
  if (!row) return null;
  return (await checkPassword(String(password), row.password_hash)) ? row : null;
}

const removeUser = (sql, id) => sql`DELETE FROM app_users WHERE id = ${id}`;

// ===== 会话 =====
async function createSession(sql, userId) {
  const token = randomHex(32);
  await sql`DELETE FROM app_sessions WHERE expires_at < now()`;
  await sql`INSERT INTO app_sessions (token, user_id, expires_at)
    VALUES (${token}, ${userId}, now() + make_interval(days => ${SESSION_TTL_DAYS}))`;
  return token;
}

async function userByToken(sql, token) {
  if (!token) return null;
  const rows = await sql`SELECT u.id, u.username, u.created_at
    FROM app_sessions s JOIN app_users u ON u.id = s.user_id
    WHERE s.token = ${token} AND s.expires_at > now() LIMIT 1`;
  return rows[0] || null;
}

const destroySession = (sql, token) =>
  token ? sql`DELETE FROM app_sessions WHERE token = ${token}` : Promise.resolve();

// ===== 用户数据 =====
async function readState(sql, userId) {
  const rows = await sql`SELECT state FROM app_user_state WHERE user_id = ${userId}`;
  const state = rows[0] && rows[0].state;
  return state && typeof state === "object" ? state : {};
}

async function writeState(sql, userId, state) {
  const rows = await sql`INSERT INTO app_user_state (user_id, state, updated_at)
    VALUES (${userId}, ${JSON.stringify(state || {})}::jsonb, now())
    ON CONFLICT (user_id) DO UPDATE SET state = EXCLUDED.state, updated_at = now()
    RETURNING updated_at`;
  return { savedAt: new Date(rows[0].updated_at).toISOString() };
}

// ===== 鉴权接口 =====
function tokenOf(request) {
  const m = (request.headers.get("authorization") || "").match(/^Bearer\s+(.+)$/i);
  return m ? m[1].trim() : "";
}

async function readJSON(request) {
  try {
    return await request.json();
  } catch (e) {
    return null;
  }
}

async function handleApi(request, env) {
  const url = new URL(request.url);
  const path = url.pathname;
  const method = request.method;

  if (path === "/api/health") {
    const out = { ok: true, hasKey: !!env.GLM_API_KEY, mode: "workers" };
    try {
      const rows = await db(env.DATABASE_URL)`SELECT current_database() AS name`;
      out.db = { ok: true, name: rows[0].name };
    } catch (e) {
      out.db = { ok: false, error: e.message };
    }
    return json(200, out);
  }

  // 智谱接口透传：不解析请求体，直接流转发，避免大图 base64 占用 CPU
  if (path.startsWith("/api/glm")) {
    if (!env.GLM_API_KEY) return fail(503, "NO_API_KEY", "后端未配置 GLM_API_KEY");
    const base = (env.GLM_API_BASE || "https://open.bigmodel.cn/api/paas/v4").replace(/\/$/, "");
    const target = base + path.replace(/^\/api\/glm/, "");
    const upstream = await fetch(target, {
      method,
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${env.GLM_API_KEY}` },
      body: method === "GET" || method === "HEAD" ? undefined : request.body
    });
    return new Response(upstream.body, {
      status: upstream.status,
      headers: { "Content-Type": upstream.headers.get("content-type") || "application/json" }
    });
  }

  // 菜谱库：Workers 无文件系统，返回空列表（本地特征抓取仍由 Node 版负责）
  if (path === "/api/recipes/library" || path === "/api/recipes/trending") {
    return json(200, { count: 0, items: [], note: "Workers 版不提供抓取缓存" });
  }

  const isAuth = path.startsWith("/api/auth/");
  const isState = path === "/api/state";
  if (!isAuth && !isState) return fail(404, "NOT_FOUND", "接口不存在");
  if (!env.DATABASE_URL) return fail(503, "DB_UNAVAILABLE", "未配置 DATABASE_URL");

  const sql = db(env.DATABASE_URL);
  try {
    await ensureSchema(sql);

    if (path === "/api/auth/register" && method === "POST") {
      const body = await readJSON(request);
      if (!body) return fail(400, "BAD_BODY", "请求格式有误");
      const invalid = validateCredentials(body.username, body.password);
      if (invalid) return fail(400, "INVALID_INPUT", invalid);
      if (await findByName(sql, body.username)) return fail(409, "USERNAME_TAKEN", "该用户名已被注册");
      const user = await createUser(sql, body.username, body.password);
      const token = await createSession(sql, user.id);
      await writeState(sql, user.id, {});
      return json(200, { ok: true, token, user: publicUser(user) });
    }

    if (path === "/api/auth/login" && method === "POST") {
      const body = await readJSON(request);
      if (!body) return fail(400, "BAD_BODY", "请求格式有误");
      const user = await verifyUser(sql, body.username, body.password);
      if (!user) return fail(401, "BAD_CREDENTIALS", "用户名或密码不正确");
      const token = await createSession(sql, user.id);
      return json(200, { ok: true, token, user: publicUser(user) });
    }

    if (path === "/api/auth/logout" && method === "POST") {
      await destroySession(sql, tokenOf(request));
      return json(200, { ok: true });
    }

    const user = await userByToken(sql, tokenOf(request));
    if (!user) return fail(401, "UNAUTHORIZED", "登录已失效，请重新登录");

    if (path === "/api/auth/me" && method === "GET") return json(200, { ok: true, user: publicUser(user) });

    if (path === "/api/auth/account" && method === "DELETE") {
      await removeUser(sql, user.id);
      return json(200, { ok: true });
    }

    if (isState && method === "GET") return json(200, { ok: true, state: await readState(sql, user.id) });

    if (isState && method === "PUT") {
      const body = await readJSON(request);
      if (!body || typeof body !== "object" || Array.isArray(body)) return fail(400, "BAD_BODY", "数据格式有误");
      const meta = await writeState(sql, user.id, body);
      return json(200, { ok: true, savedAt: meta.savedAt });
    }

    return fail(404, "NOT_FOUND", "接口不存在");
  } catch (e) {
    if (e.code === "USERNAME_TAKEN") return fail(409, "USERNAME_TAKEN", "该用户名已被注册");
    if (e.code === "23505") return fail(409, "USERNAME_TAKEN", "该用户名已被注册");
    const dbDown = ["ECONNREFUSED", "28P01", "3D000", "ENOTFOUND", "ETIMEDOUT", "57P03"].includes(e.code);
    if (dbDown) return fail(503, "DB_UNAVAILABLE", "数据库不可用，请检查 DATABASE_URL");
    return fail(500, "SERVER_ERROR", e.message || "服务器内部错误");
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === "OPTIONS") {
      return new Response(null, {
        status: 204,
        headers: {
          "Access-Control-Allow-Origin": "*",
          "Access-Control-Allow-Headers": "Content-Type, Authorization",
          "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS"
        }
      });
    }
    if (url.pathname.startsWith("/api/")) return handleApi(request, env);
    // 其余交给静态资源（SPA 回退已在 wrangler.toml 的 not_found_handling 中配置）
    return env.ASSETS.fetch(request);
  }
};