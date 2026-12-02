// PostgreSQL 连接与建表（pg 驱动）
// 连接参数优先级：DATABASE_URL > PG* 变量 > 本机默认值
//   本机默认：127.0.0.1:5432 / postgres / 库名 shiguangzhichu
import pg from "pg";
import { env } from "./env.js";

const { Pool, Client } = pg;

function dbNameFromUrl() {
  if (!env.DATABASE_URL) return "";
  try {
    return new URL(env.DATABASE_URL).pathname.replace(/^\//, "");
  } catch (e) {
    return "";
  }
}

export const DB_NAME = dbNameFromUrl() || env.PGDATABASE || "shiguangzhichu";

function sslOption() {
  const s = String(env.PGSSL || "").toLowerCase();
  if (s === "true" || s === "require" || s === "prefer") return { rejectUnauthorized: false };
  if (s === "false" || s === "disable") return false;
  // 未显式配置时跟随连接串里的 sslmode（Neon 等云库默认要求 SSL）
  if (env.DATABASE_URL && /sslmode=(require|prefer|verify)/i.test(env.DATABASE_URL)) {
    return { rejectUnauthorized: false };
  }
  return false;
}

function baseConfig(database) {
  if (env.DATABASE_URL) {
    return { connectionString: env.DATABASE_URL, ssl: sslOption() };
  }
  return {
    host: env.PGHOST || "127.0.0.1",
    port: parseInt(env.PGPORT || "5432", 10),
    user: env.PGUSER || "postgres",
    password: env.PGPASSWORD || "",
    database,
    ssl: sslOption()
  };
}

function withDatabase(cfg, database) {
  if (!cfg.connectionString) return { ...cfg, database };
  const u = new URL(cfg.connectionString);
  u.pathname = "/" + database;
  return { ...cfg, connectionString: u.toString() };
}

function quoteIdent(name) {
  return '"' + String(name).replace(/"/g, '""') + '"';
}

// 首次运行时目标库可能还不存在，自动建库（3D000 = invalid_catalog_name）
async function ensureDatabase() {
  const probe = new Client(baseConfig(DB_NAME));
  try {
    await probe.connect();
    await probe.end();
    return;
  } catch (e) {
    await probe.end().catch(() => {});
    if (e.code !== "3D000") throw e;
  }
  const admin = new Client(withDatabase(baseConfig("postgres"), "postgres"));
  await admin.connect();
  try {
    await admin.query(`CREATE DATABASE ${quoteIdent(DB_NAME)}`);
  } finally {
    await admin.end();
  }
}

const SCHEMA = `
CREATE TABLE IF NOT EXISTS app_users (
  id            TEXT PRIMARY KEY,
  username      TEXT NOT NULL,
  password_hash TEXT NOT NULL,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS app_users_username_key
  ON app_users (lower(username));

CREATE TABLE IF NOT EXISTS app_sessions (
  token      TEXT PRIMARY KEY,
  user_id    TEXT NOT NULL REFERENCES app_users(id) ON DELETE CASCADE,
  expires_at TIMESTAMPTZ NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS app_sessions_user_idx ON app_sessions (user_id);

CREATE TABLE IF NOT EXISTS app_user_state (
  user_id    TEXT PRIMARY KEY REFERENCES app_users(id) ON DELETE CASCADE,
  state      JSONB NOT NULL DEFAULT '{}'::jsonb,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
`;

let pool = null;

export function getPool() {
  if (!pool) {
    pool = new Pool({ ...baseConfig(DB_NAME), max: 6, idleTimeoutMillis: 30000 });
    pool.on("error", (e) => console.error("[pg] 连接池异常:", e.message));
  }
  return pool;
}

export const dbStatus = { ok: false, error: null };

export async function initDb() {
  if (!env.DATABASE_URL && !env.PGPASSWORD) {
    throw new Error("未配置 PGPASSWORD（或 DATABASE_URL），请在 .env 中填写数据库密码");
  }
  await ensureDatabase();
  const p = getPool();
  await p.query(SCHEMA);
  dbStatus.ok = true;
  dbStatus.error = null;
  const r = await p.query("SELECT current_database() AS db, inet_server_port() AS port");
  return r.rows[0];
}

export async function closeDb() {
  if (pool) {
    await pool.end();
    pool = null;
  }
}

// 库暂时不可用时（例如启动时还没配好密码）每次请求重试一次连接，恢复后自动可用
let attempt = null;
export async function ensureDb() {
  if (dbStatus.ok) return true;
  if (!attempt) {
    attempt = initDb()
      .then(() => true)
      .catch((e) => {
        dbStatus.ok = false;
        dbStatus.error = e.message;
        return false;
      })
      .finally(() => {
        attempt = null;
      });
  }
  return attempt;
}

export const query = (text, values) => getPool().query(text, values);