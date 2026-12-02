<#
.SYNOPSIS
  食光智厨 —— 项目初始化脚本
.DESCRIPTION
  按 wiki/ 中定义的架构，在当前目录生成完整的前端工程脚手架（原生 JS + Vite），
  并安装依赖。全程非交互，不会触碰已有的 wiki/ 与 .screenshots/ 目录。
.PARAMETER SkipInstall
  跳过 npm install，仅生成文件。
.PARAMETER Force
  覆盖已存在的同名工程文件（默认不覆盖，以保护已有修改）。
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\init.ps1
#>

param(
  [switch]$SkipInstall,
  [switch]$Force
)

$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
if (-not $root) { $root = (Get-Location).Path }

$utf8NoBom = New-Object System.Text.UTF8Encoding $false

function Write-File([string]$rel, [string]$content) {
  $path = Join-Path $root $rel
  if ((Test-Path $path) -and -not $Force) {
    Write-Host "  跳过(已存在): $rel" -ForegroundColor DarkGray
    return
  }
  $dir = Split-Path $path -Parent
  if ($dir -and -not (Test-Path $dir)) {
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
  }
  [System.IO.File]::WriteAllText($path, $content, $utf8NoBom)
  Write-Host "  生成: $rel" -ForegroundColor Green
}

Write-Host "==> 食光智厨 项目初始化" -ForegroundColor Cyan
Write-Host "    根目录: $root" -ForegroundColor DarkGray

# ───────────────────────────── 根配置 ─────────────────────────────
Write-File "package.json" @'
{
  "name": "shiguangzhichu",
  "private": true,
  "version": "0.1.0",
  "type": "module",
  "description": "食光智厨——AI 驱动的一日三餐管家",
  "scripts": {
    "dev": "vite",
    "build": "vite build",
    "preview": "vite preview",
    "server": "node server/index.js",
    "start": "node server/index.js"
  },
  "devDependencies": {
    "vite": "^5.4.10"
  },
  "engines": {
    "node": ">=20"
  },
  "dependencies": {
    "pg": "^8.23.1"
  }
}
'@

Write-File "vite.config.js" @'
import { defineConfig } from "vite";

export default defineConfig({
  server: {
    host: true,
    port: 5173,
    proxy: {
      "/api/glm": {
        target: "http://localhost:3001",
        changeOrigin: true
      },
      "/api/health": {
        target: "http://localhost:3001",
        changeOrigin: true
      },
      "/api/auth": {
        target: "http://localhost:3001",
        changeOrigin: true
      },
      "/api/state": {
        target: "http://localhost:3001",
        changeOrigin: true
      },
      "/api/price": {
        target: "http://localhost:3000",
        changeOrigin: true,
        rewrite: (p) => p.replace(/^\/api\/price/, "")
      }
    }
  },
  build: {
    outDir: "dist",
    target: "es2020"
  }
});
'@

Write-File ".gitignore" @'
node_modules
dist
.env
.env.local
dist-ssr
*.local
.DS_Store
.vscode/*
!.vscode/extensions.json
'@

Write-File ".env.example" @'
# ============ 食光智厨 后端代理配置 ============
# 复制本文件为 .env 并填入你的 Key；.env 已被 .gitignore 忽略，不会提交到仓库。
# Key 仅存在于服务端，由后端代理注入 Authorization 头，前端不会接触到 Key。

# 智谱 AI API Key（必填）
# 获取方式：访问 https://open.bigmodel.cn 注册并创建 API Key
GLM_API_KEY=

# 智谱接口基础地址（默认即可，一般无需修改）
GLM_API_BASE=https://open.bigmodel.cn/api/paas/v4

# 聚合数据「菜谱大全」接口 Key（可选）
# 配置后：推荐候选池会合并真实菜谱库；不配置则只用豆果抓取 + 内置白名单
# 接口：https://apis.juhe.cn/fapigx/caipu/query
JUHE_RECIPE_KEY=

# 后端代理服务端口（前端 Vite 代理会转发到这里）
PORT=3001

# ============ PostgreSQL（账号体系与按用户隔离的数据） ============
# 方式一：分别填写 PG* 变量（本机默认即可）
PGHOST=127.0.0.1
PGPORT=5432
PGUSER=postgres
PGPASSWORD=
PGDATABASE=shiguangzhichu
# 远程库需要 SSL 时改成 true
PGSSL=false

# 方式二：直接给连接串（优先级高于上面的 PG* 变量）
# DATABASE_URL=postgres://user:password@127.0.0.1:5432/shiguangzhichu
'@
Write-File "render.yaml" @'
# Render 部署蓝图：免费 Web 服务 + Neon 免费 PostgreSQL
# 用法：把仓库推送到 GitHub → Render 新建 Blueprint 并选中本文件 → 填写两个密钥
services:
  - type: web
    name: shiguangzhichu
    runtime: node
    plan: free
    region: singapore
    buildCommand: npm install && npm run build
    startCommand: node server/index.js
    healthCheckPath: /api/health
    envVars:
      - key: NODE_VERSION
        value: "20.18.0"
      # Neon 控制台里的连接串，形如 postgresql://user:pass@ep-xxx.ap-southeast-1.aws.neon.tech/neondb?sslmode=require
      - key: DATABASE_URL
        sync: false
      - key: PGSSL
        value: "true"
      - key: GLM_API_KEY
        sync: false
      - key: GLM_API_BASE
        value: https://open.bigmodel.cn/api/paas/v4
'@

Write-File "server/index.js" @'
// 食光智厨 后端代理服务（零依赖，纯 Node）
// 职责：1) 转发 /api/glm/* 到智谱接口并注入 API Key（Key 不暴露给前端）
//       2) 生产模式下托管 dist/ 静态文件（SPA 回退到 index.html）
// 启动：node server/index.js  （Key 从同目录上一级的 .env 读取）
import http from "node:http";
import https from "node:https";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { fetchTrending, readTrending, startScheduler } from "./trendingCrawler.js";
import { fetchJuheRecipes, readJuheRecipes, startJuheScheduler } from "./juheRecipe.js";
import { env } from "./env.js";
import { initDb, dbStatus, DB_NAME } from "./db.js";
import { handleApi } from "./auth.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, "..");

const API_KEY = (env.GLM_API_KEY || "").trim();
const JUHE_KEY = (env.JUHE_RECIPE_KEY || "").trim();
const GLM_BASE = (env.GLM_API_BASE || "https://open.bigmodel.cn/api/paas/v4").replace(/\/$/, "");
const PORT = parseInt(env.PORT || "3001", 10);
const DIST = path.join(ROOT, "dist");

const MIME = {
  ".html": "text/html; charset=utf-8",
  ".js": "application/javascript; charset=utf-8",
  ".mjs": "application/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".svg": "image/svg+xml",
  ".ico": "image/x-icon",
  ".woff2": "font/woff2",
  ".map": "application/json"
};

function setCORS(res) {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "Content-Type, Authorization");
  res.setHeader("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS");
}

function sendJSON(res, status, obj) {
  const body = JSON.stringify(obj);
  res.writeHead(status, { "Content-Type": "application/json; charset=utf-8" });
  res.end(body);
}

// 转发到智谱：注入 Authorization，透传请求体
function proxyToGLM(req, res) {
  if (!API_KEY) {
    sendJSON(res, 503, { code: "NO_API_KEY", message: "后端未配置 GLM_API_KEY，请在项目根目录 .env 中填写。" });
    return;
  }
  const upstreamPath = req.url.replace(/^\/api\/glm/, "");
  const target = new URL(GLM_BASE + upstreamPath);

  let body = [];
  req.on("data", (c) => body.push(c));
  req.on("end", () => {
    const payload = Buffer.concat(body);
    const upstreamReq = https.request(
      {
        method: req.method,
        hostname: target.hostname,
        port: target.port || 443,
        path: target.pathname + target.search,
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${API_KEY}`,
          "Content-Length": payload.length
        }
      },
      (upstreamRes) => {
        res.writeHead(upstreamRes.statusCode || 502, {
          "Content-Type": upstreamRes.headers["content-type"] || "application/json"
        });
        upstreamRes.pipe(res);
      }
    );
    upstreamReq.on("error", (e) => {
      sendJSON(res, 502, { code: "UPSTREAM_ERROR", message: "上游请求失败：" + e.message });
    });
    upstreamReq.write(payload);
    upstreamReq.end();
  });
}

// 托管 dist 静态文件，SPA 回退 index.html
function serveStatic(req, res) {
  let urlPath = decodeURIComponent(req.url.split("?")[0]);
  if (urlPath === "/") urlPath = "/index.html";
  let filePath = path.join(DIST, urlPath);
  // 防目录穿越
  if (!filePath.startsWith(DIST)) {
    sendJSON(res, 403, { message: "forbidden" });
    return;
  }
  fs.readFile(filePath, (err, data) => {
    if (err) {
      // SPA 回退
      fs.readFile(path.join(DIST, "index.html"), (e2, html) => {
        if (e2) {
          sendJSON(res, 404, { message: "not found", hint: "请先运行 npm run build 生成 dist" });
          return;
        }
        res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
        res.end(html);
      });
      return;
    }
    const ext = path.extname(filePath).toLowerCase();
    res.writeHead(200, { "Content-Type": MIME[ext] || "application/octet-stream" });
    res.end(data);
  });
}

const server = http.createServer(async (req, res) => {
  setCORS(res);
  if (req.method === "OPTIONS") {
    res.writeHead(204);
    res.end();
    return;
  }
  if (req.url === "/api/health") {
    sendJSON(res, 200, {
      ok: true,
      hasKey: !!API_KEY,
      glmBase: GLM_BASE,
      db: { ok: dbStatus.ok, name: DB_NAME, error: dbStatus.error }
    });
    return;
  }
  // 账号体系与按用户隔离的数据（PostgreSQL）
  if (await handleApi(req, res)) return;
  if (req.url.startsWith("/api/glm")) {
    proxyToGLM(req, res);
    return;
  }
  // 菜品趋势：读取上次抓取结果（前端暂未展示，供后续接入）
  if (req.url === "/api/recipes/trending") {
    readTrending().then((data) => sendJSON(res, 200, data));
    return;
  }
  // 真实菜谱候选库：豆果抓取 + 聚合数据（若已配置 JUHE_RECIPE_KEY）
  if (req.url === "/api/recipes/library") {
    Promise.all([readTrending(), readJuheRecipes()]).then(([douguo, juhe]) => {
      const items = [
        ...(douguo.items || []).map((i) => ({ title: i.title, url: i.url, cover: i.cover, source: "豆果美食" })),
        ...(juhe.items || []).map((i) => ({ title: i.title, source: i.source || "聚合数据" }))
      ];
      sendJSON(res, 200, { count: items.length, items });
    });
    return;
  }
  // 手动触发一次抓取
  if (req.url === "/api/recipes/refresh" && req.method === "POST") {
    fetchTrending()
      .then((data) => sendJSON(res, 200, { ok: true, count: data.count, fetchedAt: data.fetchedAt }))
      .catch((e) => sendJSON(res, 502, { ok: false, message: e.message }));
    return;
  }
  serveStatic(req, res);
});

// 先连库建表，再对外提供服务；库不可用时仍启动（账号接口会返回 503）
async function bootstrap() {
  try {
    const info = await initDb();
    console.log(`  PostgreSQL: 已连接 ✓ (库 ${info.db} / 端口 ${info.port})`);
  } catch (e) {
    dbStatus.ok = false;
    dbStatus.error = e.message;
    console.error(`  PostgreSQL: 连接失败 ✗ ${e.message}`);
    console.error("  请在 .env 中配置 PGHOST/PGPORT/PGUSER/PGPASSWORD/PGDATABASE（或 DATABASE_URL）");
  }

  server.listen(PORT, () => {
    console.log(`\n  食光智厨 后端代理已启动`);
    console.log(`  端口: ${PORT}`);
    console.log(`  GLM_BASE: ${GLM_BASE}`);
    console.log(`  API Key: ${API_KEY ? "已配置 ✓" : "未配置 ✗（请在 .env 填写 GLM_API_KEY）"}`);
    console.log(`  静态托管: ${fs.existsSync(DIST) ? "dist/ 已就绪" : "dist/ 不存在（开发模式由 Vite 提供前端）"}\n`);
  });

  // 菜品趋势定时抓取（每日一次，写入 data/recipes-trending.json）
  startScheduler({
    intervalHours: 24,
    log: (msg) => console.log(msg)
  });

  // 聚合数据菜谱缓存（配置了 JUHE_RECIPE_KEY 才启用，每 24 小时刷新）
  if (JUHE_KEY) {
    startJuheScheduler(JUHE_KEY, { log: (msg) => console.log(msg) });
    console.log("  聚合菜谱: 已配置 ✓");
  } else {
    console.log("  聚合菜谱: 未配置（可选，.env 填写 JUHE_RECIPE_KEY）");
  }
}

bootstrap();
'@

Write-File "server/env.js" @'
// 极简 .env 解析（不引入 dotenv 依赖），供 db / auth / 主服务共用
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
export const ROOT = path.resolve(__dirname, "..");

export function loadEnv() {
  const envPath = path.join(ROOT, ".env");
  if (!fs.existsSync(envPath)) return {};
  const out = {};
  for (const line of fs.readFileSync(envPath, "utf8").split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$/);
    if (m) out[m[1]] = m[2].replace(/^["']|["']$/g, "");
  }
  return out;
}

// 真实环境变量优先于 .env（部署平台通过环境变量注入配置）
export const env = { ...loadEnv(), ...process.env };
'@

Write-File "server/db.js" @'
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
'@

Write-File "server/userStore.js" @'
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
'@

Write-File "server/auth.js" @'
// 账号与数据同步接口（挂载在 server/index.js）
//   POST   /api/auth/register  注册（用户名 + 密码）
//   POST   /api/auth/login     登录，返回 token
//   POST   /api/auth/logout    退出登录（作废 token）
//   GET    /api/auth/me        当前登录用户
//   DELETE /api/auth/account   注销账号（连带删除该账号数据）
//   GET    /api/state          读取当前账号的业务数据
//   PUT    /api/state          覆盖保存当前账号的业务数据
// 鉴权方式：Authorization: Bearer <token>（token 存前端 localStorage）
import {
  createUser,
  createSession,
  destroySession,
  findByName,
  publicUser,
  readState,
  removeUser,
  userByToken,
  validateCredentials,
  verifyUser,
  writeState
} from "./userStore.js";
import { ensureDb } from "./db.js";

const MAX_BODY = 6 * 1024 * 1024; // 6MB，足够容纳图片 base64 之外的业务数据

function sendJSON(res, status, obj) {
  const body = JSON.stringify(obj);
  res.writeHead(status, { "Content-Type": "application/json; charset=utf-8" });
  res.end(body);
}

function fail(res, status, code, message) {
  sendJSON(res, status, { ok: false, code, message });
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    let size = 0;
    const chunks = [];
    req.on("data", (c) => {
      size += c.length;
      if (size > MAX_BODY) {
        reject(new Error("请求体过大"));
        req.destroy();
        return;
      }
      chunks.push(c);
    });
    req.on("end", () => {
      const raw = Buffer.concat(chunks).toString("utf8");
      if (!raw) return resolve({});
      try {
        resolve(JSON.parse(raw));
      } catch (e) {
        resolve(null);
      }
    });
    req.on("error", reject);
  });
}

function tokenOf(req) {
  const auth = req.headers["authorization"] || "";
  const m = auth.match(/^Bearer\s+(.+)$/i);
  return m ? m[1].trim() : "";
}

// 返回 true 表示该请求已被本模块处理
export async function handleApi(req, res) {
  const pathname = new URL(req.url, "http://localhost").pathname;
  const method = req.method || "GET";
  const isAuth = pathname.startsWith("/api/auth/");
  const isState = pathname === "/api/state";
  if (!isAuth && !isState) return false;

  // 数据库不可用时直接给出明确指引（连接恢复后会自动重试）
  if (!(await ensureDb())) {
    fail(res, 503, "DB_UNAVAILABLE", "数据库不可用，请检查 .env 中的 PG 连接配置（PGHOST/PGUSER/PGPASSWORD/PGDATABASE 或 DATABASE_URL）");
    return true;
  }

  try {
    // ===== 注册 =====
    if (pathname === "/api/auth/register" && method === "POST") {
      const body = await readBody(req);
      if (!body) {
        fail(res, 400, "BAD_BODY", "请求格式有误");
        return true;
      }
      const invalid = validateCredentials(body.username, body.password);
      if (invalid) {
        fail(res, 400, "INVALID_INPUT", invalid);
        return true;
      }
      if (await findByName(body.username)) {
        fail(res, 409, "USERNAME_TAKEN", "该用户名已被注册");
        return true;
      }
      const user = await createUser(body.username, body.password);
      const token = await createSession(user.id);
      await writeState(user.id, {});
      sendJSON(res, 200, { ok: true, token, user: publicUser(user) });
      return true;
    }

    // ===== 登录 =====
    if (pathname === "/api/auth/login" && method === "POST") {
      const body = await readBody(req);
      if (!body) {
        fail(res, 400, "BAD_BODY", "请求格式有误");
        return true;
      }
      const user = await verifyUser(body.username, body.password);
      if (!user) {
        fail(res, 401, "BAD_CREDENTIALS", "用户名或密码不正确");
        return true;
      }
      const token = await createSession(user.id);
      sendJSON(res, 200, { ok: true, token, user: publicUser(user) });
      return true;
    }

    // ===== 退出 =====
    if (pathname === "/api/auth/logout" && method === "POST") {
      await destroySession(tokenOf(req));
      sendJSON(res, 200, { ok: true });
      return true;
    }

    // 以下接口都需要登录
    const user = await userByToken(tokenOf(req));
    if (!user) {
      fail(res, 401, "UNAUTHORIZED", "登录已失效，请重新登录");
      return true;
    }

    // ===== 当前用户 =====
    if (pathname === "/api/auth/me" && method === "GET") {
      sendJSON(res, 200, { ok: true, user: publicUser(user) });
      return true;
    }

    // ===== 注销账号 =====
    if (pathname === "/api/auth/account" && method === "DELETE") {
      await removeUser(user.id);
      sendJSON(res, 200, { ok: true });
      return true;
    }

    // ===== 读取该账号的数据 =====
    if (isState && method === "GET") {
      sendJSON(res, 200, { ok: true, state: await readState(user.id) });
      return true;
    }

    // ===== 保存该账号的数据 =====
    if (isState && method === "PUT") {
      const body = await readBody(req);
      if (!body || typeof body !== "object" || Array.isArray(body)) {
        fail(res, 400, "BAD_BODY", "数据格式有误");
        return true;
      }
      const meta = await writeState(user.id, body);
      sendJSON(res, 200, { ok: true, savedAt: meta.savedAt });
      return true;
    }

    fail(res, 404, "NOT_FOUND", "接口不存在");
    return true;
  } catch (e) {
    // 数据库不可用时给出明确指引，而不是笼统的 500
    const dbDown = ["ECONNREFUSED", "28P01", "3D000", "ENOTFOUND", "ETIMEDOUT", "57P03"].includes(e.code);
    if (dbDown) {
      fail(res, 503, "DB_UNAVAILABLE", "数据库不可用，请检查 .env 中的 PG 连接配置");
      return true;
    }
    fail(res, 500, "SERVER_ERROR", e.message || "服务器内部错误");
    return true;
  }
}
'@

Write-File "server/juheRecipe.js" @'
// 聚合数据「菜谱大全（fapigx）」接入：按常用食材关键词拉取真实菜谱，缓存 24 小时
// Key 只存在于后端 .env，不下发前端
import fs from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const DATA_DIR = path.resolve(__dirname, "..", "data");
const CACHE_FILE = path.join(DATA_DIR, "juhe-recipes.json");
const API = "https://apis.juhe.cn/fapigx/caipu/query";
const TTL = 24 * 3600 * 1000;

// 覆盖常见家常食材，保证候选池多样（每个词 1 次请求，控制在免费额度内）
const WORDS = [
  "番茄", "鸡蛋", "土豆", "豆腐", "鸡肉", "猪肉",
  "牛肉", "青菜", "面条", "米饭", "茄子", "黄瓜",
  "排骨", "虾", "鱼", "香菇", "白菜", "萝卜",
  "豆角", "菠菜", "南瓜", "玉米", "羊肉", "早餐"
];

async function readCache() {
  try {
    return JSON.parse(await fs.readFile(CACHE_FILE, "utf8"));
  } catch {
    return { fetchedAt: 0, items: [] };
  }
}

export async function readJuheRecipes() {
  return readCache();
}

export async function fetchJuheRecipes(apiKey, { force = false, log = console.log } = {}) {
  if (!apiKey) return { fetchedAt: 0, items: [] };
  const cache = await readCache();
  if (!force && cache.fetchedAt && Date.now() - cache.fetchedAt < TTL) return cache;

  const items = [];
  let okCount = 0;
  for (const word of WORDS) {
    const url = `${API}?key=${encodeURIComponent(apiKey)}&word=${encodeURIComponent(word)}&num=6&page=1`;
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 15000);
    try {
      const res = await fetch(url, { signal: ctrl.signal });
      if (!res.ok) continue;
      const data = await res.json();
      if (data.error_code !== 0) continue;
      okCount++;
      (data.result?.list || []).forEach((it) => {
        const title = String(it.cp_name || "").trim();
        if (title) items.push({ id: String(it.id || ""), title, source: "聚合数据" });
      });
    } catch {
      // 单个关键词失败不影响整体
    } finally {
      clearTimeout(timer);
    }
  }

  if (!items.length && cache.items.length) return cache; // 全部失败时保留旧缓存
  const dedup = [...new Map(items.map((i) => [i.title, i])).values()];
  const payload = { fetchedAt: Date.now(), items: dedup };
  await fs.mkdir(DATA_DIR, { recursive: true });
  await fs.writeFile(CACHE_FILE, JSON.stringify(payload, null, 2), "utf8");
  log(`[juhe] 菜谱缓存更新：${dedup.length} 条（${okCount}/${WORDS.length} 个关键词成功）`);
  return payload;
}

// 启动后延迟执行一次，之后每 24 小时刷新（有缓存且未过期时直接跳过）
export function startJuheScheduler(apiKey, { log = console.log } = {}) {
  if (!apiKey) return { stop() {} };
  const run = () => fetchJuheRecipes(apiKey, { log }).catch((e) => log(`[juhe] 刷新失败：${e.message}`));
  const first = setTimeout(run, 12000);
  const timer = setInterval(run, TTL);
  first.unref?.();
  timer.unref?.();
  return {
    stop() {
      clearTimeout(first);
      clearInterval(timer);
    }
  };
}
'@

Write-File "server/trendingCrawler.js" @'
// 菜品趋势抓取（零依赖，纯 Node）
// 数据源：豆果美食公开页面（首页精选 / 最新 / 分类榜），无需登录
// 关键点：分类页有 WAF，直接请求返回 403；需先访问首页拿到 Cookie（XSRF-TOKEN 等）再带 Referer 请求
// 职责：定时抓取 → 解析 → 落盘 data/recipes-trending.json，供 /api/recipes/library 读取
import fs from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const DATA_DIR = path.resolve(__dirname, "..", "data");
const DATA_FILE = path.join(DATA_DIR, "recipes-trending.json");

const HOME = "https://www.douguo.com/";
const SOURCE_NAME = "豆果美食";
const LIST_PAGES = [
  "https://www.douguo.com/jingxuan", // 精选频道
  "https://www.douguo.com/zuixin"    // 最新菜谱
];
// 分类榜：/caipu/<分类>/<排序>/<页>；排序 0=综合最佳、2=做过最多（实测两组几乎不重叠）
const CATEGORIES = [
  "家常菜", "热菜", "凉菜", "汤", "主食", "早餐", "海鲜", "甜品",
  "烘焙", "粥", "川菜", "粤菜", "湘菜", "东北菜", "下饭菜", "素食"
];
const SORTS = ["0", "2"];
const MAX_ITEMS = 800;
const REQ_GAP = 2200; // 请求间隔，避免触发 429 频控
const UA =
  "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0 Safari/537.36";

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// 解析首页 / 精选 / 最新：每个 <li class="item"> 内取第一个 cookbook 链接 + 封面图 alt
export function parseTrending(html) {
  if (!html || typeof html !== "string") return [];
  const items = [];
  const blocks = html.split(/<li[^>]*class=["'][^"']*\bitem\b[^"']*["'][^>]*>/i);
  for (const block of blocks.slice(1)) {
    const link = block.match(/href="\/cookbook\/(\d+)\.html"/);
    const img = block.match(/<img[^>]*?src="([^"]+)"[^>]*?alt="([^"]{1,60})"/);
    if (!link || !img) continue;
    const title = cleanTitle(img[2]);
    if (!title) continue;
    items.push({
      id: link[1],
      title,
      url: `https://www.douguo.com/cookbook/${link[1]}.html`,
      cover: img[1],
      source: SOURCE_NAME
    });
  }
  const seen = new Set();
  return items.filter((it) => (seen.has(it.id) ? false : (seen.add(it.id), true))).slice(0, 30);
}

// 解析分类榜：<a href="/cookbook/123.html" ... title="菜名"> 或 <img ... alt="菜名">
export function parseCategoryPage(html) {
  if (!html || typeof html !== "string") return [];
  const raw = [];
  for (const m of html.matchAll(/href="\/cookbook\/(\d+)\.html"[^>]*?title="([^"]{1,120})"/g)) {
    raw.push({ id: m[1], title: m[2] });
  }
  for (const m of html.matchAll(/href="\/cookbook\/(\d+)\.html"[^>]*>[\s\S]{0,400}?<img[^>]*?src="([^"]+)"[^>]*?alt="([^"]{1,120})"/g)) {
    raw.push({ id: m[1], title: m[3], cover: m[2] });
  }
  const out = [];
  for (const it of raw) {
    const title = cleanTitle(it.title);
    if (!isDishName(title)) continue;
    out.push({
      id: it.id,
      title,
      url: `https://www.douguo.com/cookbook/${it.id}.html`,
      cover: it.cover || "",
      source: SOURCE_NAME
    });
  }
  return [...new Map(out.map((i) => [i.id, i])).values()];
}

// 清洗标题：去掉话题标签、方括号前缀，并剥离「香甜 / 入口即化 / 自制」这类修饰前缀
const PREFIX_WORD = /^(下饭菜|下酒菜|的|之|川菜之|川菜|粤菜|湘菜版|湘菜|鲁菜|浙菜|东北菜|韩式|日式|香甜|经典|少油的|入口即化|简单美味|绝味|自制|菜鸟级|传统|营养|健康|快手|美味|地道|正宗|家常版|懒人版|懒人|夏日清爽|夏日|秋日|冬日|冬季|春季|早餐)/;
function cleanTitle(raw) {
  let s = String(raw || "")
    .replace(/&amp;/g, "&")
    .replace(/^#.*?#\s*/g, "")
    .replace(/【[^】]*】/g, "")
    .replace(/\s+/g, "")
    .trim();
  let prev = "";
  while (s !== prev) {
    prev = s;
    const next = s.replace(PREFIX_WORD, "");
    if ([...next].length < 2) break;
    s = next;
  }
  return s;
}

const BAD_WORD = /(菜谱|做法|教程|合集|大全|攻略|笔记|食谱|早餐集|不一般|来袭|返场|神仙|全世界|懒人|零失败|秘制|必学|必备|收藏|盘点|测评|菜鸟|营养|快手|健康|美味|经典|传统|正宗|地道|自制|绝味|入口即化|香甜|少油|碧根果|碧根|脆爽|鲜香)/;
const CAT_WORD = /(家常菜|热菜|凉菜|川菜|粤菜|湘菜|鲁菜|浙菜|东北菜|海鲜|甜品|烘焙|素食|早餐|午餐|主食|汤羹)$/;
const DISH_HINT = /[汤饭面粥饼肉鱼虾蛋豆丝片包饺卷糕丸排鸡牛猪菇笋瓜藕茄椒薯粉条馍蟹贝蛤菜]|沙拉|意面|三明治|披萨/;

// 是否像一道菜名：2-8 个汉字、不含营销词 / 纯分类名、含食材或菜品特征字
export function isDishName(name) {
  if (!name) return false;
  const len = [...name].length;
  if (len < 2 || len > 8) return false;
  if (!/^[\u4e00-\u9fa5]+$/.test(name)) return false;
  if (BAD_WORD.test(name) || CAT_WORD.test(name)) return false;
  return DISH_HINT.test(name);
}

function readSetCookies(res) {
  if (typeof res.headers.getSetCookie === "function") return res.headers.getSetCookie();
  const raw = res.headers.get("set-cookie") || "";
  return raw ? raw.split(/,(?=[^;]+=)/) : [];
}

// 带 Cookie / Referer 请求；429 时退避重试一次
async function httpGet(url, { cookie = "", referer = HOME, retry = 1 } = {}) {
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), 20000);
  try {
    const headers = {
      "User-Agent": UA,
      "Accept-Language": "zh-CN,zh;q=0.9",
      Accept: "text/html,application/xhtml+xml"
    };
    if (cookie) headers.Cookie = cookie;
    if (referer) headers.Referer = referer;
    const res = await fetch(url, { headers, signal: ctrl.signal });
    if (res.status === 429 && retry > 0) {
      await sleep(4000);
      return httpGet(url, { cookie, referer, retry: retry - 1 });
    }
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    return { html: await res.text(), cookies: readSetCookies(res) };
  } finally {
    clearTimeout(timer);
  }
}

export async function fetchTrending() {
  const collected = [];
  const errors = [];
  let cookie = "";

  // 1) 先访问首页：拿 Cookie，同时抓到首页「每日精选菜谱」
  try {
    const home = await httpGet(HOME);
    cookie = home.cookies.map((c) => c.split(";")[0]).join("; ");
    collected.push(...parseTrending(home.html).filter((it) => isDishName(it.title)));
  } catch (e) {
    errors.push(`首页: ${e.message}`);
  }

  // 2) 精选 / 最新列表页
  for (const url of LIST_PAGES) {
    await sleep(REQ_GAP);
    try {
      const r = await httpGet(url, { cookie });
      collected.push(...parseTrending(r.html).filter((it) => isDishName(it.title)));
    } catch (e) {
      errors.push(`${url}: ${e.message}`);
    }
  }

  // 3) 分类榜（每类两种排序，串行 + 间隔，避免频控）
  for (const cat of CATEGORIES) {
    for (const sort of SORTS) {
      await sleep(REQ_GAP);
      const url = `https://www.douguo.com/caipu/${encodeURIComponent(cat)}/${sort}/0`;
      try {
        const r = await httpGet(url, { cookie });
        collected.push(...parseCategoryPage(r.html));
        const fresh = r.cookies.map((c) => c.split(";")[0]).join("; ");
        if (fresh) cookie = fresh;
      } catch (e) {
        errors.push(`${cat}/${sort}: ${e.message}`);
      }
    }
  }

  if (!collected.length) throw new Error("所有源抓取失败：" + errors.join("; "));

  // 与历史库合并去重（按菜名去重，同一道菜不同做法只留一条）
  const prev = await readTrending();
  const map = new Map();
  [...(prev.items || []), ...collected].forEach((it) => {
    if (!it || !it.id) return;
    const title = cleanTitle(it.title);
    if (!isDishName(title)) return;
    if (!map.has(title)) map.set(title, { ...it, title });
  });
  const merged = [...map.values()].slice(-MAX_ITEMS);
  const payload = {
    fetchedAt: new Date().toISOString(),
    source: HOME,
    sourceName: SOURCE_NAME,
    count: merged.length,
    items: merged
  };
  await fs.mkdir(DATA_DIR, { recursive: true });
  await fs.writeFile(DATA_FILE, JSON.stringify(payload, null, 2), "utf8");
  if (errors.length) payload.errors = errors;
  return payload;
}

export async function readTrending() {
  try {
    const raw = await fs.readFile(DATA_FILE, "utf8");
    return JSON.parse(raw);
  } catch {
    return { fetchedAt: null, source: HOME, sourceName: SOURCE_NAME, count: 0, items: [] };
  }
}

// 启动后 8 秒抓一次，之后每 intervalHours 小时抓一次
export function startScheduler({ intervalHours = 24, log = console.log } = {}) {
  const run = async (tag) => {
    try {
      const p = await fetchTrending();
      log(`[trending] ${tag}抓取成功：${p.count} 条 → data/recipes-trending.json`);
      if (p.errors?.length) log(`[trending] 部分页面失败：${p.errors.slice(0, 3).join("; ")}`);
    } catch (e) {
      log(`[trending] ${tag}抓取失败：${e.message}`);
    }
  };
  const first = setTimeout(() => run("首次"), 8000);
  const timer = setInterval(() => run("定时"), intervalHours * 3600 * 1000);
  first.unref?.();
  timer.unref?.();
  return {
    stop() {
      clearTimeout(first);
      clearInterval(timer);
    }
  };
}
'@

# ───────────────────────────── 样式 ─────────────────────────────
Write-File "src/styles/variables.css" @'
:root {
  /* 绿色品牌色阶（保留深绿主色，扩展层次） */
  --brand: #2e7d32;
  --brand-dark: #1b5e20;
  --brand-mid: #43a047;
  --brand-light: #66bb6a;
  --brand-50: #e8f5e9;
  --brand-100: #c8e6c9;

  /* 中性色（带冷绿调，替代纯灰） */
  --bg: #f2f7f3;
  --bg-soft: #eaf3ec;
  --card: #ffffff;
  --text: #1f2a24;
  --text-soft: #4a5a50;
  --muted: #7a8a80;
  --border: #e0e9e2;
  --border-soft: #eef4f0;

  /* 状态色 */
  --warn: #f57c00;
  --danger: #e53935;
  --info: #1976d2;

  /* 圆角 scale */
  --radius: 14px;
  --radius-sm: 10px;
  --radius-lg: 20px;
  --radius-pill: 999px;

  /* 间距 scale（命名按语义） */
  --space-xs: 6px;
  --space-sm: 10px;
  --space: 14px;
  --space-md: 18px;
  --space-lg: 24px;
  --space-xl: 32px;

  /* 阴影 scale（统一带绿色调，与品牌一致） */
  --shadow-sm: 0 1px 3px rgba(27, 94, 32, .08);
  --shadow-md: 0 4px 16px rgba(27, 94, 32, .10);
  --shadow-lg: 0 10px 30px rgba(27, 94, 32, .14);

  /* 动效曲线 */
  --ease-out: cubic-bezier(0.22, 1, 0.36, 1);
  --ease-in-out: cubic-bezier(0.65, 0, 0.35, 1);
  --ease-out-quart: cubic-bezier(0.25, 1, 0.5, 1);
  --ease-out-expo: cubic-bezier(0.16, 1, 0.3, 1);
  /* 轻微回弹：只用于 chip / 图标这类小元素，不用于整体位移 */
  --ease-spring: cubic-bezier(0.34, 1.42, 0.64, 1);
}
'@

Write-File "src/styles/base.css" @'
* { box-sizing: border-box; }
html { -webkit-text-size-adjust: 100%; }
body {
  margin: 0;
  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC",
    "Microsoft YaHei", sans-serif;
  background: var(--bg);
  /* 顶部一抹绿色光晕，与品牌头呼应，避免背景单调扁平 */
  background-image:
    radial-gradient(1100px 380px at 50% -12%, rgba(67, 160, 71, .12), transparent 62%);
  background-attachment: fixed;
  color: var(--text);
  -webkit-font-smoothing: antialiased;
  -moz-osx-font-smoothing: grayscale;
  line-height: 1.55;
}
#app {
  max-width: 720px;
  margin: 0 auto;
  min-height: 100vh;
  position: relative;
}
a { color: var(--brand); text-decoration: none; }
button { font-family: inherit; }
::selection { background: var(--brand-100); color: var(--brand-dark); }

/* 尊重用户的减少动画偏好 */
@media (prefers-reduced-motion: reduce) {
  * {
    animation-duration: 0.01ms !important;
    animation-iteration-count: 1 !important;
    transition-duration: 0.01ms !important;
  }
}
'@

Write-File "src/styles/components.css" @'
/* ===== 顶部品牌头：绿色渐变 + 圆角底部 + 装饰光晕 ===== */
.app-header {
  position: relative;
  padding: 28px 20px 32px;
  background: linear-gradient(135deg, var(--brand-dark) 0%, var(--brand) 55%, var(--brand-mid) 100%);
  color: #fff;
  border-bottom-left-radius: 24px;
  border-bottom-right-radius: 24px;
  overflow: hidden;
  box-shadow: var(--shadow-md);
}
.app-header::after {
  content: "";
  position: absolute;
  right: -34px; top: -46px;
  width: 170px; height: 170px;
  background: radial-gradient(circle, rgba(255, 255, 255, .20), transparent 70%);
  border-radius: 50%;
  pointer-events: none;
}
.app-header h1 {
  margin: 0;
  font-size: 25px;
  font-weight: 800;
  letter-spacing: .5px;
  display: flex; align-items: center; gap: 9px;
  position: relative; z-index: 1;
}
.app-header h1 .logo { font-size: 23px; filter: drop-shadow(0 1px 2px rgba(0,0,0,.15)); }
.app-header p {
  margin: 7px 0 0;
  font-size: 13px;
  opacity: .9;
  font-weight: 400;
  position: relative; z-index: 1;
}

/* ===== 视图容器：切换淡入 ===== */
.view {
  padding: var(--space-md) var(--space) var(--space-xl);
  animation: viewIn .38s var(--ease-out) both;
}
@keyframes viewIn {
  from { opacity: 0; transform: translateY(9px); }
  to   { opacity: 1; transform: translateY(0); }
}

/* ===== 卡片：白底 + 柔影 + 圆角 + 悬浮微抬 ===== */
.card {
  background: var(--card);
  border: 1px solid var(--border-soft);
  border-radius: var(--radius);
  padding: var(--space-md);
  margin-bottom: var(--space);
  box-shadow: var(--shadow-sm);
  transition: transform .25s var(--ease-out), box-shadow .25s var(--ease-out);
}
.card:hover { transform: translateY(-2px); box-shadow: var(--shadow-md); }
.card h3 {
  margin: 0 0 var(--space-xs);
  font-size: 17px;
  font-weight: 700;
  color: var(--text);
  display: flex; align-items: center; gap: 8px;
}
.card h3 .ic { font-size: 18px; }

/* ===== 底部导航：毛玻璃 + 图标 + 选中胶囊 ===== */
.tabbar {
  position: fixed; bottom: 0; left: 50%;
  transform: translateX(-50%);
  width: 100%; max-width: 720px;
  display: flex;
  background: rgba(255, 255, 255, .86);
  backdrop-filter: saturate(180%) blur(14px);
  -webkit-backdrop-filter: saturate(180%) blur(14px);
  border-top: 1px solid var(--border);
  padding: 6px 4px calc(6px + env(safe-area-inset-bottom));
  z-index: 50;
}
.tabbar a {
  flex: 1;
  display: flex; flex-direction: column; align-items: center; gap: 3px;
  padding: 8px 0;
  font-size: 11px;
  color: var(--muted);
  border-radius: var(--radius-sm);
  transition: color .2s var(--ease-out), background .2s var(--ease-out), transform .2s var(--ease-out);
  text-decoration: none;
}
.tabbar a .ic { font-size: 20px; line-height: 1; }
.tabbar a:hover { color: var(--brand); }
.tabbar a.active {
  color: var(--brand);
  font-weight: 600;
  background: var(--brand-50);
}
.tabbar a.active .ic { transform: translateY(-1px); }

/* ===== 按钮 ===== */
button, .btn {
  border: none;
  cursor: pointer;
  font-size: 14px;
  font-weight: 600;
  padding: 10px 20px;
  border-radius: var(--radius-sm);
  background: var(--brand);
  color: #fff;
  box-shadow: var(--shadow-sm);
  transition: transform .15s var(--ease-out), box-shadow .2s var(--ease-out), background .2s var(--ease-out), opacity .2s;
}
button:hover, .btn:hover { background: var(--brand-dark); box-shadow: var(--shadow-md); }
button:active, .btn:active { transform: scale(.97); }
button:disabled, .btn:disabled {
  background: var(--brand-100);
  color: var(--brand-dark);
  opacity: .75;
  cursor: not-allowed;
  box-shadow: none;
}
.btn-block { display: block; width: 100%; }

/* ===== 表单控件 ===== */
input[type="text"], input[type="number"], input[type="date"], select, textarea {
  font-family: inherit;
  font-size: 14px;
  padding: 10px 12px;
  border: 1px solid var(--border);
  border-radius: var(--radius-sm);
  background: #fff;
  color: var(--text);
  outline: none;
  transition: border-color .2s var(--ease-out), box-shadow .2s var(--ease-out);
}
input:focus, select:focus, textarea:focus {
  border-color: var(--brand-mid);
  box-shadow: 0 0 0 3px var(--brand-50);
}
select {
  appearance: none;
  -webkit-appearance: none;
  padding-right: 34px;
  background-image: url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='14' height='14' viewBox='0 0 24 24' fill='none' stroke='%232e7d32' stroke-width='2.5' stroke-linecap='round' stroke-linejoin='round'%3E%3Cpolyline points='6 9 12 15 18 9'%3E%3C/polyline%3E%3C/svg%3E");
  background-repeat: no-repeat;
  background-position: right 11px center;
  background-size: 14px;
}
/* 隐藏原生 file，由 label 触发（首页上传区） */
input[type="file"].hidden-file { display: none; }

/* ===== 上传点击区 ===== */
.upload-zone {
  display: block;
  border: 2px dashed var(--brand-100);
  border-radius: var(--radius);
  padding: 26px 16px;
  text-align: center;
  cursor: pointer;
  background: var(--brand-50);
  transition: border-color .2s var(--ease-out), background .2s var(--ease-out), transform .15s var(--ease-out);
}
.upload-zone:hover { border-color: var(--brand-light); background: #f0f9f1; }
.upload-zone:active { transform: scale(.99); }
.upload-zone .ic { font-size: 34px; display: block; margin-bottom: 6px; }
.upload-zone .title { font-size: 15px; font-weight: 600; color: var(--brand-dark); }
.upload-zone .hint { font-size: 12px; color: var(--muted); margin-top: 4px; }

/* 上传后：图片留在绿框内，隐藏原有占位文字，仅保留虚线框 + 图片 */
.upload-zone.has-image { padding: 6px; }
.upload-zone.has-image .ic,
.upload-zone.has-image .title,
.upload-zone.has-image .hint { display: none; }
.upload-zone .preview-img {
  display: block;
  width: 100%;
  max-height: 280px;
  object-fit: cover;
  border-radius: var(--radius-sm);
}

/* ===== 场景 chip 选择 ===== */
.chips { display: flex; flex-wrap: wrap; gap: 8px; }
.chip {
  padding: 7px 14px;
  border-radius: var(--radius-pill);
  border: 1px solid var(--border);
  background: #fff;
  font-size: 13px;
  color: var(--text-soft);
  cursor: pointer;
  transition: all .2s var(--ease-out);
}
.chip:hover { border-color: var(--brand-light); color: var(--brand); }
.chip.active {
  background: var(--brand);
  border-color: var(--brand);
  color: #fff;
  box-shadow: var(--shadow-sm);
}

/* ===== 统计概览卡 ===== */
.stat-grid {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 10px;
  margin-bottom: var(--space);
}
.stat-card {
  background: var(--card);
  border: 1px solid var(--border-soft);
  border-radius: var(--radius);
  padding: 14px 10px;
  text-align: center;
  box-shadow: var(--shadow-sm);
}
.stat-card .num { font-size: 24px; font-weight: 800; color: var(--brand); line-height: 1.1; }
.stat-card .num.warn { color: var(--warn); }
.stat-card .num.danger { color: var(--danger); }
.stat-card .lbl { font-size: 11px; color: var(--muted); margin-top: 4px; }

/* ===== 标签 ===== */
.tag {
  display: inline-block;
  padding: 3px 11px;
  border-radius: var(--radius-pill);
  background: var(--brand-50);
  color: var(--brand-dark);
  font-size: 12px;
  font-weight: 500;
  margin: 2px 4px 2px 0;
}
.tag.warn { background: #fff3e0; color: #e65100; }
.tag.danger { background: #ffebee; color: #c62828; }

/* ===== 图表 ===== */
.bar-chart { display: flex; align-items: stretch; gap: 8px; height: 170px; padding: 8px 0 0; }
.bar-chart .bar-col { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.bar-chart .bar-wrap { flex: 1; display: flex; align-items: flex-end; }
.bar-chart .bar {
  width: 100%;
  background: linear-gradient(180deg, var(--brand-light), var(--brand));
  border-radius: 6px 6px 0 0;
  position: relative;
  transition: transform .2s var(--ease-out);
}
.bar-chart .bar:hover { transform: scaleY(1.03); transform-origin: bottom; }
.bar-chart .bar span { position: absolute; top: -18px; left: 0; right: 0; text-align: center; font-size: 11px; color: var(--text-soft); }
.bar-chart .bar-label { margin-top: 6px; font-size: 11px; color: var(--muted); text-align: center; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.stacked { display: flex; height: 20px; border-radius: 10px; overflow: hidden; background: var(--border); }
.stacked .used { background: var(--brand); transition: width .4s var(--ease-out); }
.stacked .wasted { background: var(--danger); transition: width .4s var(--ease-out); }

/* ===== 库存列表项 ===== */
.inv-item {
  display: flex; align-items: center; justify-content: space-between;
  padding: 10px 0;
  border-bottom: 1px solid var(--border-soft);
}
.inv-item:last-child { border-bottom: none; }
.inv-item .name { font-weight: 600; color: var(--text); }
.inv-item .meta { font-size: 12px; color: var(--muted); }

/* ===== 文本 ===== */
.muted { color: var(--muted); font-size: 12px; }

/* ===== 空状态 ===== */
.empty {
  text-align: center;
  padding: 44px 20px;
  color: var(--muted);
}
.empty .ic { font-size: 44px; display: block; margin-bottom: 10px; opacity: .75; }
.empty .t { font-size: 14px; color: var(--text-soft); font-weight: 500; margin: 2px 0; }
.empty .s { font-size: 12px; }

/* ===== 今餐清单（餐单页） ===== */
.mp-head { margin-bottom: 2px; }
.mp-title { font-size: 18px; color: var(--text); }
.mp-list { display: flex; flex-direction: column; gap: 8px; margin-top: 8px; }
.mp-row {
  display: flex; align-items: center; justify-content: space-between; gap: 10px;
  padding: 9px 12px;
  background: var(--brand-50);
  border-radius: var(--radius-sm);
}
.mp-name { font-weight: 600; color: var(--text); flex: 1; }
.mp-amt { font-size: 12px; color: var(--muted); }
.mp-price { font-size: 13px; font-weight: 700; color: var(--brand-dark); min-width: 56px; text-align: right; }
.mp-total {
  margin-top: 12px; padding-top: 10px;
  border-top: 1px dashed var(--border);
  font-size: 14px; color: var(--text-soft); text-align: right;
}
.mp-total b { color: var(--brand-dark); font-size: 16px; }
.mp-steps { margin: 8px 0 0; padding-left: 22px; }
.mp-steps li { margin: 7px 0; line-height: 1.65; color: var(--text-soft); }
.mp-actions { margin-top: 14px; }
.mp-back {
  display: block; text-align: center; text-decoration: none;
  margin-top: 8px; padding: 10px 20px;
  background: var(--brand-50); color: var(--brand-dark);
  border-radius: var(--radius-sm); font-weight: 600; font-size: 14px;
  transition: background .2s var(--ease-out);
}
.mp-back:hover { background: var(--brand-100); }

/* ===== 库存页：录入按钮组 ===== */
.inv-add-bar { display: flex; flex-wrap: wrap; gap: 8px; margin: 4px 0 14px; }
.inv-add-bar .btn { flex: 1; min-width: 108px; padding: 9px 12px; font-size: 13px; }

/* ===== 库存列表项（扩展：信息区 + 操作按钮） ===== */
.inv-item { gap: 10px; }
.inv-item .inv-info { flex: 1; min-width: 0; }
.inv-ops { display: flex; flex-wrap: wrap; gap: 6px; justify-content: flex-end; }
.inv-op {
  padding: 4px 10px; font-size: 12px; font-weight: 600;
  border: 1px solid var(--border); background: #fff; color: var(--text-soft);
  border-radius: var(--radius-sm); cursor: pointer;
  transition: border-color .15s, color .15s, background .15s;
}
.inv-op:hover { border-color: var(--brand); color: var(--brand-dark); }
.inv-op.danger { color: #c62828; border-color: #ffcdd2; }
.inv-op.danger:hover { background: #ffebee; border-color: #ef9a9a; }
.inv-op.disabled { opacity: .4; cursor: not-allowed; color: var(--muted); border-color: var(--border); }

/* 分类筛选 chip 条 */
.inv-filter-bar { margin: 0 0 14px; }

/* 已过期条目：淡化视觉 */
.inv-expired { opacity: .55; background: repeating-linear-gradient(45deg, transparent 0 8px, rgba(229,57,53,.04) 8px 9px); border-radius: 6px; padding-left: 4px; padding-right: 4px; }

/* ===== 表单栅格（弹窗内） ===== */
.form-grid { display: flex; flex-direction: column; gap: 12px; }
.form-row { display: flex; flex-direction: column; gap: 5px; }
.form-row label { font-size: 12px; font-weight: 600; color: var(--text-soft); }
.form-row-2 { flex-direction: row; gap: 10px; }
.form-row-2 > div { flex: 1; display: flex; flex-direction: column; gap: 5px; }

/* ===== 通用弹窗 ===== */
.modal-mask {
  position: fixed; inset: 0; background: rgba(0,0,0,.4);
  display: flex; align-items: center; justify-content: center;
  z-index: 999; padding: 16px; animation: fadeIn .2s ease-out;
}
@keyframes fadeIn { from { opacity: 0; } to { opacity: 1; } }
.modal-card {
  background: var(--card); border-radius: var(--radius);
  padding: 20px; max-width: 520px; width: 100%;
  max-height: 85vh; overflow: auto; box-shadow: var(--shadow-md);
  animation: popIn .25s var(--ease-out);
}
@keyframes popIn { from { transform: translateY(12px) scale(.97); opacity: 0; } to { transform: none; opacity: 1; } }
.modal-card h3 { margin: 0 0 14px; font-size: 17px; color: var(--text); }
.modal-body { color: var(--text-soft); }
.modal-footer { display: flex; gap: 10px; justify-content: flex-end; margin-top: 18px; }
.modal-cancel { background: #f5f5f5; color: var(--text-soft); box-shadow: none; }
.modal-cancel:hover { background: #e8e8e8; }

/* ===== 拍照确认列表 ===== */
.conf-head { display: grid; grid-template-columns: minmax(84px, 1fr) 52px 44px 58px 42px 110px 24px; gap: 6px; font-size: 11px; color: var(--muted); font-weight: 600; padding: 0 2px 6px; }
.conf-row { display: grid; grid-template-columns: minmax(84px, 1fr) 52px 44px 58px 42px 110px 24px; gap: 6px; align-items: center; margin-bottom: 7px; }
.conf-row input { padding: 7px 8px; font-size: 13px; width: 100%; min-width: 0; }
.conf-row select { width: 100%; min-width: 0; padding: 7px 8px; font-size: 13px; border: 1px solid var(--border); border-radius: 6px; background: #fff; }
.conf-del { background: #ffebee; color: #c62828; border: none; border-radius: 6px; cursor: pointer; font-size: 14px; padding: 7px 0; line-height: 1; }
.conf-del:hover { background: #ffcdd2; }

/* ===== 头部右上角：账号胶囊 ===== */
[hidden] { display: none !important; }
.header-top {
  display: flex; align-items: center; justify-content: space-between; gap: 10px;
  position: relative; z-index: 2;
  margin-bottom: 8px;
}
.app-header .header-top .greet { margin: 0; }
.user-chip {
  display: inline-flex; align-items: center; gap: 6px;
  padding: 3px 11px 3px 3px;
  border-radius: var(--radius-pill);
  background: rgba(255, 255, 255, .18);
  color: #fff; text-decoration: none; font-size: 12px; font-weight: 600;
  border: 1px solid rgba(255, 255, 255, .28);
  transition: background .2s var(--ease-out), transform .2s var(--ease-out);
  flex: 0 0 auto;
}
.user-chip:hover { background: rgba(255, 255, 255, .30); transform: translateY(-1px); }
.user-chip .av {
  width: 22px; height: 22px; border-radius: 50%;
  background: #fff; color: var(--brand-dark);
  display: flex; align-items: center; justify-content: center;
  font-size: 11px; font-weight: 800;
}
.user-chip.guest .av { background: rgba(255, 255, 255, .6); color: #3f6a4a; }
.user-chip .nm { max-width: 88px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }

/* ===== 登录 / 注册页 ===== */
body.auth-mode .tabbar { display: none; }
body.auth-mode .view { padding-bottom: var(--space-lg); }

.auth-hero { text-align: center; padding: 6px 0 16px; }
.auth-hero .auth-logo {
  font-size: 38px; display: inline-block; line-height: 1;
  animation: authFloat 4.5s var(--ease-in-out) infinite;
}
@keyframes authFloat {
  0%, 100% { transform: translateY(0); }
  50% { transform: translateY(-6px); }
}
.auth-hero h2 { margin: 10px 0 6px; font-size: 20px; font-weight: 800; color: var(--text); }
.auth-hero p { margin: 0; }

.auth-card { padding: 16px 16px 18px; }
.auth-tabs {
  display: flex; gap: 4px;
  background: var(--brand-50);
  border-radius: var(--radius-pill);
  padding: 4px;
  margin-bottom: 16px;
}
.auth-tab {
  flex: 1;
  padding: 8px 0;
  font-size: 14px; font-weight: 600;
  background: transparent; color: var(--text-soft);
  border-radius: var(--radius-pill);
  box-shadow: none;
  transition: background .2s var(--ease-out), color .2s var(--ease-out), box-shadow .2s var(--ease-out);
}
.auth-tab:hover { background: transparent; color: var(--brand); box-shadow: none; }
.auth-tab.active { background: #fff; color: var(--brand-dark); box-shadow: var(--shadow-sm); }
.auth-tab.active:hover { background: #fff; color: var(--brand-dark); }

.auth-field { display: block; margin-bottom: 12px; }
.auth-field > span { display: block; font-size: 12px; color: var(--muted); margin-bottom: 5px; }
.auth-field input {
  width: 100%; box-sizing: border-box;
  font-family: inherit; font-size: 14px;
  padding: 11px 12px;
  border: 1px solid var(--border);
  border-radius: var(--radius-sm);
  background: #fff; color: var(--text);
  outline: none;
  transition: border-color .2s var(--ease-out), box-shadow .2s var(--ease-out);
}
.auth-field input:focus { border-color: var(--brand-mid); box-shadow: 0 0 0 3px var(--brand-50); }

.auth-err {
  min-height: 16px; margin: 0 0 8px;
  font-size: 12px; color: var(--danger);
  opacity: 0; transform: translateY(-2px);
  transition: opacity .18s var(--ease-out), transform .18s var(--ease-out);
}
.auth-err.show { opacity: 1; transform: translateY(0); }

.auth-foot { margin-top: 14px; text-align: center; }
.auth-foot .muted { margin: 6px 0 0; }
.auth-guest {
  background: transparent; color: var(--brand);
  box-shadow: none; font-size: 13px; padding: 6px 12px;
}
.auth-guest:hover { background: var(--brand-50); color: var(--brand-dark); box-shadow: none; }

/* ===== 我的：账号卡 ===== */
.account-row { display: flex; align-items: center; gap: 12px; }
.account-av {
  width: 44px; height: 44px; flex: 0 0 auto;
  border-radius: 50%;
  display: flex; align-items: center; justify-content: center;
  background: linear-gradient(135deg, var(--brand-mid), var(--brand-dark));
  color: #fff; font-size: 18px; font-weight: 800;
  box-shadow: var(--shadow-sm);
}
.account-av.guest { background: #d5e0d8; color: #5c6b62; }
.account-info { min-width: 0; }
.account-name { font-size: 16px; font-weight: 700; color: var(--text); }
.account-ops { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 14px; }
.account-ops button { font-size: 13px; padding: 8px 14px; }
.btn-ghost { background: var(--brand-50); color: var(--brand-dark); box-shadow: none; }
.btn-ghost:hover { background: var(--brand-100); color: var(--brand-dark); box-shadow: none; }
.btn-danger { background: #ffebee; color: #c62828; box-shadow: none; }
.btn-danger:hover { background: #ffcdd2; color: #b71c1c; box-shadow: none; }
'@

Write-File "src/styles/motion.css" @'
/* ===== 动效层 =====
   原则：动画只做增强，不阻碍操作；所有效果都在 prefers-reduced-motion 下降级
   （base.css 已统一把动画时长压到 0.01ms） */

@keyframes fxRise {
  from { opacity: 0; transform: translate3d(0, 10px, 0); }
  to   { opacity: 1; transform: translate3d(0, 0, 0); }
}
@keyframes fxPop {
  0%   { opacity: 0; transform: scale(.94); }
  60%  { opacity: 1; transform: scale(1.02); }
  100% { opacity: 1; transform: scale(1); }
}
@keyframes fxFade { from { opacity: 0; } to { opacity: 1; } }
@keyframes fxFloat {
  0%, 100% { transform: translateY(0); }
  50%      { transform: translateY(-6px); }
}
@keyframes fxShimmer {
  from { background-position: -180% 0; }
  to   { background-position: 180% 0; }
}
@keyframes fxRipple {
  from { opacity: .22; transform: scale(0); }
  to   { opacity: 0; transform: scale(1); }
}
@keyframes fxIconPop {
  0%   { transform: translateY(0) scale(1); }
  45%  { transform: translateY(-3px) scale(1.16); }
  100% { transform: translateY(-1px) scale(1.04); }
}
@keyframes fxBlob {
  0%, 100% { transform: translate3d(0, 0, 0) scale(1); }
  50%      { transform: translate3d(-16px, 14px, 0) scale(1.1); }
}
@keyframes fxGrowY {
  from { opacity: 0; transform: scaleY(.04); }
  to   { opacity: 1; transform: scaleY(1); }
}
@keyframes fxDot {
  0%, 80%, 100% { opacity: .25; transform: translateY(0); }
  40%           { opacity: 1; transform: translateY(-3px); }
}

/* ===== 入场：卡片 / 列表 / 统计块错峰上浮 ===== */
.card,
.stat-grid > .stat-card,
.mp-list > .mp-row,
.inv-item,
.chips > .chip {
  /* backwards：动画结束后交还给 CSS，避免覆盖 hover 的 transform */
  animation: fxRise .44s var(--ease-out-quart) backwards;
  animation-delay: calc(var(--i, 0) * 55ms);
}

.stat-grid > .stat-card { animation-name: fxPop; animation-duration: .42s; }
.chips > .chip { animation-duration: .34s; }

/* ===== 顶部品牌头：滚动收窄 + 光斑缓慢漂移 ===== */
.app-header {
  transition: padding .32s var(--ease-out-quart), box-shadow .32s var(--ease-out-quart),
    border-radius .32s var(--ease-out-quart);
}
.app-header h1 { transition: font-size .32s var(--ease-out-quart); }
.app-header.scrolled {
  padding: 16px 20px 18px;
  box-shadow: var(--shadow-lg);
  border-bottom-left-radius: 18px;
  border-bottom-right-radius: 18px;
}
.app-header.scrolled h1 { font-size: 21px; }

.app-header .greet {
  margin: 0 0 6px;
  font-size: 12px;
  letter-spacing: .3px;
  opacity: .88;
  position: relative;
  z-index: 1;
}
.app-header .blob {
  position: absolute;
  border-radius: 50%;
  pointer-events: none;
  background: radial-gradient(circle, rgba(255, 255, 255, .16), transparent 70%);
  animation: fxBlob 15s ease-in-out infinite;
}
.app-header .blob.b1 {
  left: -52px;
  top: -74px;
  width: 190px;
  height: 190px;
}
.app-header .blob.b2 {
  right: auto;
  left: -40px;
  bottom: -60px;
  width: 150px;
  height: 150px;
  animation-duration: 19s;
  animation-direction: reverse;
}

/* ===== 底部导航：顶部指示条滑入 + 图标轻弹 ===== */
.tabbar a { position: relative; }
.tabbar a::after {
  content: "";
  position: absolute;
  top: 0;
  left: 50%;
  width: 22px;
  height: 3px;
  border-radius: 0 0 3px 3px;
  background: var(--brand);
  opacity: 0;
  transform: translateX(-50%) scaleX(.2);
  transition: opacity .22s var(--ease-out-quart), transform .3s var(--ease-spring);
  pointer-events: none;
}
.tabbar a.active::after { opacity: 1; transform: translateX(-50%) scaleX(1); }
.tabbar a.active .ic { animation: fxIconPop .42s var(--ease-spring); }

/* ===== 交互反馈：水波纹 / 按压 / 悬浮 ===== */
button, .btn, .chip, .inv-op, .mp-back { position: relative; overflow: hidden; }
.fx-ripple {
  position: absolute;
  border-radius: 50%;
  background: currentColor;
  pointer-events: none;
  transform: scale(0);
  animation: fxRipple .58s var(--ease-out-quart) forwards;
}

button:active, .btn:active, .chip:active, .inv-op:active, .tabbar a:active {
  transform: scale(.965);
}
button, .btn { transition: transform .14s var(--ease-out-quart), box-shadow .24s var(--ease-out-quart),
  background .2s var(--ease-out-quart), opacity .2s var(--ease-out-quart); }

.stat-card { transition: transform .26s var(--ease-out-quart), box-shadow .26s var(--ease-out-quart); }
.stat-card .num { transition: color .3s var(--ease-out-quart); }
.inv-item { transition: background .2s var(--ease-out-quart), padding-left .2s var(--ease-out-quart); }
.mp-row { transition: background .2s var(--ease-out-quart); }
.tag { transition: transform .2s var(--ease-out-quart), background .2s var(--ease-out-quart); }
.upload-zone .ic { transition: transform .3s var(--ease-spring); }
.upload-zone:hover .ic { transform: translateY(-3px) scale(1.08); }

@media (hover: hover) and (pointer: fine) {
  button:hover:not(:disabled), .btn:hover:not(:disabled) { transform: translateY(-1px); }
  .stat-card:hover { transform: translateY(-3px); box-shadow: var(--shadow-md); }
  .stat-card:hover .num { color: var(--brand-mid); }
  .inv-item:hover { background: var(--brand-50); padding-left: 6px; }
  .mp-row:hover { background: var(--brand-100); }
  .tag:hover { transform: translateY(-1px); }
}

/* ===== 空状态：插画轻轻浮动 ===== */
.empty .ic { animation: fxFloat 4.2s ease-in-out infinite; }

/* ===== 加载骨架 + 等待文案 ===== */
.sk {
  border-radius: 8px;
  background: linear-gradient(90deg, #eef4f0 25%, #f8fcf9 37%, #eef4f0 63%);
  background-size: 220% 100%;
  animation: fxShimmer 1.2s linear infinite;
}
.sk-line { height: 11px; margin: 9px 0; }
.sk-line.w30 { width: 30%; }
.sk-line.w45 { width: 45%; }
.sk-line.w60 { width: 60%; }
.sk-line.w75 { width: 75%; }
.sk-title { height: 16px; margin-bottom: 12px; }
.sk-card-wrap { pointer-events: none; }

.loading-hint {
  display: flex;
  align-items: center;
  gap: 8px;
  margin: 0 0 10px;
  font-size: 13px;
  color: var(--text-soft);
}
.loading-dots { display: inline-flex; gap: 3px; }
.loading-dots i {
  width: 5px;
  height: 5px;
  border-radius: 50%;
  background: var(--brand-mid);
  animation: fxDot 1.1s ease-in-out infinite;
}
.loading-dots i:nth-child(2) { animation-delay: .16s; }
.loading-dots i:nth-child(3) { animation-delay: .32s; }

/* ===== 弹窗：遮罩模糊 + 内容轻微弹出 ===== */
.modal-mask {
  backdrop-filter: blur(2px);
  -webkit-backdrop-filter: blur(2px);
  animation: fxFade .18s var(--ease-out-quart);
}
.modal-card { animation: fxPop .3s var(--ease-spring); }

/* ===== 图表：柱子自下而上生长 ===== */
.bar-chart .bar {
  transform-origin: bottom;
  animation: fxGrowY .5s var(--ease-out-quart) backwards;
  animation-delay: calc(var(--i, 0) * 45ms);
}
'@
# ───────────────────────────── 入口 ─────────────────────────────
Write-File "src/main.js" @'
import "./styles/variables.css";
import "./styles/base.css";
import "./styles/components.css";
import "./styles/motion.css";
import { createStore } from "./store/store.js";
import reducers, { initialState } from "./store/actions.js";
import {
  persist,
  hydrate,
  setActiveUser,
  hasGuestData,
  hasRemoteData,
  clearGuestData
} from "./store/persistence.js";
import { initRouter } from "./router.js";
import { initApp } from "./app.js";
import { installMotion } from "./utils/motion.js";
import { authService } from "./services/authService.js";
import { CONFIG } from "./config.js";

// 启动：先确认登录态并拉取该账号的数据，再渲染
async function boot() {
  let user = null;
  let remote = null;

  if (authService.hasToken()) {
    try {
      user = await authService.me();
      remote = await authService.fetchState();
    } catch (e) {
      // 401 = token 过期；其它错误（如后端/数据库不可用）先退回本机缓存
      if (e.status === 401) authService.clearToken();
      else console.warn("账号数据读取失败，先使用本机缓存：", e.message);
    }
  }
  if (user) setActiveUser(user.id);

  // 云端有数据以云端为准，否则用该账号的本机缓存
  let persisted = user ? (hasRemoteData(remote) ? remote : hydrate(user.id)) : hydrate(null);

  // 首次登录：本机有游客数据时询问是否导入
  if (user && !hasRemoteData(remote) && hasGuestData()) {
    if (window.confirm(`检测到本机存有游客模式的数据，是否导入到账号「${user.username}」？`)) {
      persisted = hydrate(null);
      clearGuestData();
    }
  }

  // 深层合并 ui：恢复持久化的 selectedRecipe，同时保留 initialState 里其余 ui 默认值
  const store = createStore({
    state: {
      ...initialState,
      ...persisted,
      user,
      ui: { ...initialState.ui, ...((persisted && persisted.ui) || {}) }
    },
    reducers,
    middleware: [persist]
  });

  // 首帧会触发一次持久化：游客只写本机，登录用户同时写库
  store.dispatch({ type: "INVENTORY_CHECK_EXPIRY" });

  initApp(store);
  initRouter(store);
  installMotion();

  // 定时复检临期
  setInterval(() => store.dispatch({ type: "INVENTORY_CHECK_EXPIRY" }), CONFIG.EXPIRY_CHECK_INTERVAL);
}

boot();
'@

Write-File "src/config.js" @'
export const CONFIG = {
  GLM_API_BASE: "/api/glm",
  GLM_MODEL: "glm-4v",
  PRICE_API_BASE: "/api/price",
  REQUEST_TIMEOUT: 30000,
  EXPIRY_CHECK_INTERVAL: 5 * 60 * 1000
};
'@

# ───────────────────────────── 路由 & 布局 ─────────────────────────────
Write-File "src/router.js" @'
import { renderRecommend } from "./modules/recommend/index.js";
import { renderMealplan } from "./modules/mealplan/index.js";
import { renderInventory } from "./modules/inventory/index.js";
import { renderDiary } from "./modules/diary/index.js";
import { renderDashboard } from "./modules/dashboard/index.js";
import { renderNutrition } from "./modules/nutrition/index.js";
import { renderPurchase } from "./modules/purchase/index.js";
import { renderResale } from "./modules/resale/index.js";
import { renderSettings } from "./modules/settings/index.js";
import { renderAuth } from "./modules/auth/index.js";
import { playViewEnter } from "./utils/motion.js";
import { authService } from "./services/authService.js";

const routes = {
  "/": renderRecommend,
  "/mealplan": renderMealplan,
  "/inventory": renderInventory,
  "/diary": renderDiary,
  "/dashboard": renderDashboard,
  "/nutrition": renderNutrition,
  "/purchase": renderPurchase,
  "/resale": renderResale,
  "/settings": renderSettings,
  "/login": renderAuth
};

export function initRouter(store) {
  const render = () => {
    const hash = location.hash.replace(/^#/, "") || "/";
    const view = document.getElementById("view");
    if (!view) return;

    // 登录守卫：未登录且没选游客模式 → 只能停在登录页
    const loggedIn = !!store.getState().user;
    const authed = loggedIn || authService.isGuest();
    if (!authed && hash !== "/login") {
      location.hash = "#/login";
      return;
    }
    if (loggedIn && hash === "/login") {
      location.hash = "#/";
      return;
    }

    const fn = routes[hash] || routes["/"];
    document.body.classList.toggle("auth-mode", hash === "/login");
    view.innerHTML = "";
    fn(view, store.getState(), store);
    playViewEnter(view);
    document.querySelectorAll(".tabbar a").forEach((a) => {
      const on = a.getAttribute("href") === "#" + hash;
      a.classList.toggle("active", on);
      if (on) a.setAttribute("aria-current", "page");
      else a.removeAttribute("aria-current");
    });
  };
  window.addEventListener("hashchange", render);
  render();
}
'@

Write-File "src/app.js" @'
// 按时段给一句问候，让首页头部有「今天的温度」而不是固定标语
function greetingOfHour() {
  const h = new Date().getHours();
  if (h < 5) return "🌙 夜深了，简单煮点热的吧";
  if (h < 11) return "🌤️ 早安，看看冰箱里能做点什么";
  if (h < 14) return "☀️ 午饭时间，今天想吃什么";
  if (h < 18) return "🍵 下午好，提前把晚饭备好";
  if (h < 22) return "🌆 晚饭时间，用现成食材开火";
  return "🌙 夜宵也能很轻盈";
}

export function initApp(store) {
  const app = document.getElementById("app");
  app.innerHTML = `
    <header class="app-header">
      <div class="header-top">
        <p class="greet">${greetingOfHour()}</p>
        <a class="user-chip" id="user-chip" href="#/settings" aria-label="账号"></a>
      </div>
      <div class="blob b1" aria-hidden="true"></div>
      <div class="blob b2" aria-hidden="true"></div>
      <h1><span class="logo">🌿</span>食光智厨</h1>
      <p>AI 驱动的一日三餐管家</p>
    </header>
    <main id="view" class="view"></main>
    <nav class="tabbar" aria-label="主导航">
      <a href="#/" class="active" aria-current="page"><span class="ic">🍲</span>荐菜</a>
      <a href="#/inventory"><span class="ic">🧊</span>库存</a>
      <a href="#/diary"><span class="ic">📝</span>日记</a>
      <a href="#/dashboard"><span class="ic">📊</span>看板</a>
      <a href="#/nutrition"><span class="ic">💰</span>账本</a>
      <a href="#/settings"><span class="ic">👤</span>我的</a>
    </nav>
  `;

  // 头部右上角显示当前账号（游客 / 用户名首字），随登录态自动刷新
  const chip = app.querySelector("#user-chip");
  const paintChip = (state) => {
    const user = state.user;
    chip.innerHTML = `<span class="av"></span><span class="nm"></span>`;
    const av = chip.querySelector(".av");
    const nm = chip.querySelector(".nm");
    if (user) {
      av.textContent = (user.username || "我").slice(0, 1).toUpperCase();
      nm.textContent = user.username;
      chip.title = "已登录：" + user.username;
      chip.classList.remove("guest");
    } else {
      av.textContent = "游";
      nm.textContent = "游客";
      chip.title = "游客模式：数据仅存本机";
      chip.classList.add("guest");
    }
  };
  paintChip(store.getState());
  store.subscribe(paintChip);
}
'@

# ───────────────────────────── Store ─────────────────────────────
Write-File "src/store/store.js" @'
// 极简发布订阅 Store：createStore({ state, reducers, middleware })
export function createStore({ state, reducers = {}, middleware = [] }) {
  let currentState = state;
  const listeners = new Set();

  const store = {
    getState: () => currentState,
    dispatch: (action) => {
      const reducer = reducers[action.type];
      if (reducer) {
        const next = reducer(currentState, action.payload);
        if (next !== undefined) currentState = next;
      }
      middleware.forEach((m) => m(store)(action));
      listeners.forEach((fn) => fn(currentState));
    },
    subscribe: (fn) => {
      listeners.add(fn);
      return () => listeners.delete(fn);
    },
    select: (sel) => sel(currentState)
  };
  return store;
}
'@

Write-File "src/store/persistence.js" @'
// 状态持久化：本机缓存（localStorage）+ 已登录时同步到服务端（PostgreSQL）
// key 规则：游客 sgzc:state；登录用户 sgzc:state:<userId>，两人数据互不覆盖
import { authService } from "../services/authService.js";

const NS = "sgzc:";
const PERSIST_KEYS = ["inventory", "diary", "recipes", "nutritionLog", "tags", "settings", "ui"];
const DATA_KEYS = ["inventory", "diary", "recipes", "nutritionLog"];

let activeUserId = null;
let timer = null;
let pending = null;
let saving = false;

export function setActiveUser(id) {
  activeUserId = id || null;
}

function cacheKey(userId) {
  return NS + "state" + (userId ? ":" + userId : "");
}

function pick(state) {
  const slice = {};
  PERSIST_KEYS.forEach((k) => {
    if (k in state) slice[k] = state[k];
  });
  // ui 只持久化今餐清单与荐菜结果（刷新后仍可恢复），丢弃 loading / filters 等运行时状态
  if (slice.ui) {
    slice.ui = {
      selectedRecipe: slice.ui.selectedRecipe || null,
      recommendResult: slice.ui.recommendResult || null,
      recommendDetected: slice.ui.recommendDetected || []
    };
  }
  return slice;
}

function readKey(key) {
  try {
    const raw = localStorage.getItem(key);
    return raw ? JSON.parse(raw) : {};
  } catch (e) {
    return {};
  }
}

function writeCache(state) {
  try {
    localStorage.setItem(cacheKey(activeUserId), JSON.stringify(pick(state)));
  } catch (e) {
    console.warn("本地缓存写入失败", e.message);
  }
}

// 云端写入做 700ms 防抖，连续操作只发一次请求
function scheduleRemote(state) {
  if (!activeUserId) return;
  pending = pick(state);
  clearTimeout(timer);
  timer = setTimeout(flushRemote, 700);
}

async function flushRemote() {
  if (!activeUserId || !pending || saving) return;
  const payload = pending;
  pending = null;
  saving = true;
  try {
    await authService.saveState(payload);
  } catch (e) {
    pending = payload; // 失败保留，下次操作再试
    console.warn("云端同步失败", e.message);
  } finally {
    saving = false;
  }
}

export const persist = (store) => (action) => {
  const state = store.getState();
  writeCache(state);
  scheduleRemote(state);
};

export function hydrate(userId) {
  return readKey(cacheKey(userId));
}

// 本机游客模式下是否已有真实业务数据（决定要不要提示导入账号）
export function hasGuestData() {
  const d = readKey(cacheKey(null));
  return DATA_KEYS.some((k) => Array.isArray(d[k]) && d[k].length > 0);
}

export function clearGuestData() {
  try {
    localStorage.removeItem(cacheKey(null));
  } catch (e) {
    /* 忽略 */
  }
}

export function hasRemoteData(state) {
  return !!state && DATA_KEYS.some((k) => Array.isArray(state[k]) && state[k].length > 0);
}
'@

Write-File "src/store/actions.js" @'
import { daysLeft } from "../utils/date.js";
import { genId } from "../utils/id.js";

export const initialState = {
  user: null,
  inventory: [],
  diary: [],
  recipes: [],
  nutritionLog: [],
  tags: [],
  settings: { expiryThresholdDays: 3, dailyBudget: 50, defaultScene: "onePerson", theme: "light", dataRetentionDays: 90 },
  ui: { loading: false, recommendResult: null, selectedRecipe: null, filters: { tags: [], category: null } }
};

export default {
  // 登录成功：用该账号的云端（或本机缓存）数据整体替换当前状态
  USER_LOGIN: (s, { user, state }) => ({
    ...initialState,
    ...(state || {}),
    user,
    ui: { ...initialState.ui, ...((state && state.ui) || {}) }
  }),
  INVENTORY_ADD: (s, p) => ({ ...s, inventory: [...s.inventory, { id: genId("ing"), ...p }] }),
  INVENTORY_UPDATE: (s, { id, patch }) => ({ ...s, inventory: s.inventory.map((i) => (i.id === id ? { ...i, ...patch } : i)) }),
  INVENTORY_REMOVE: (s, { id }) => ({ ...s, inventory: s.inventory.filter((i) => i.id !== id) }),
  INVENTORY_CONSUME: (s, items) => {
    const inv = [...s.inventory];
    items.forEach(({ name, amount }) => {
      let rest = amount;
      inv.filter((i) => i.name === name).sort((a, b) => daysLeft(a.expiryDate) - daysLeft(b.expiryDate)).forEach((i) => {
        if (rest <= 0) return;
        const take = Math.min(i.quantity, rest);
        i.quantity -= take;
        i.usedAmount = (i.usedAmount || 0) + take;
        rest -= take;
      });
    });
    return { ...s, inventory: inv.filter((i) => i.quantity > 0) };
  },
  INVENTORY_CHECK_EXPIRY: (s) => {
    const inv = s.inventory.map((i) => {
      if (i.isPantry) return i; // 常备调料不计临期
      const d = daysLeft(i.expiryDate);
      if (d < 0 && !i.isExpired) {
        // 刚过期：累加浪费量，标记 isExpired，quantity 保留（让列表还能看见）
        const wasted = Math.max(0, i.quantity);
        return { ...i, daysLeft: d, isExpired: true, wastedAmount: (i.wastedAmount || 0) + wasted, quantity: wasted };
      }
      return { ...i, daysLeft: d, isExpired: d < 0 || !!i.isExpired };
    });
    return { ...s, inventory: inv };
  },
  INVENTORY_INBOUND: (s, gaps) => ({ ...s, inventory: [...s.inventory, ...gaps.map((g) => ({ id: genId("ing"), name: g.name, category: "其他", quantity: g.gapAmount, unit: g.unit, purchasePrice: g.estPrice || 0, purchaseDate: new Date().toISOString().slice(0, 10), expiryDate: g.expiryDate || new Date(Date.now() + 3 * 86400000).toISOString().slice(0, 10), storage: "fridge", source: "inbound", usedAmount: 0, wastedAmount: 0, tags: [] }))] }),
  // 批量入库（拍照识别确认后）：items 已由页面换算好 expiryDate，此处补默认字段
  INVENTORY_BATCH_ADD: (s, items) => {
    const today = new Date().toISOString().slice(0, 10);
    return { ...s, inventory: [...s.inventory, ...items.map((i) => ({ id: genId("ing"), source: "photo", purchaseDate: today, usedAmount: 0, wastedAmount: 0, tags: [], ...i }))] };
  },
  RECIPE_SET_RESULT: (s, { recipes, detectedIngredients = [] }) => ({ ...s, recipes: [...s.recipes, ...recipes], ui: { ...s.ui, recommendResult: recipes, recommendDetected: detectedIngredients } }),
  RECIPE_CLEAR_RESULT: (s) => ({ ...s, ui: { ...s.ui, recommendResult: null, recommendDetected: [] } }),
  MEALPLAN_CREATE: (s, plan) => ({ ...s, ui: { ...s.ui, selectedRecipe: plan } }),
  DIARY_ADD: (s, entry) => {
    const exists = s.diary.some((d) => d.date === entry.date && d.mealType === entry.mealType);
    if (exists) return s;
    return { ...s, diary: [...s.diary, { id: genId("diary"), ...entry, createdAt: Date.now() }] };
  },
  NUTRITION_LOG_ADD: (s, rec) => ({ ...s, nutritionLog: [...s.nutritionLog, { id: genId("nut"), ...rec }] }),
  TAG_TOGGLE: (s, { tagId }) => ({ ...s, tags: s.tags.map((t) => (t.id === tagId ? { ...t, enabled: !t.enabled } : t)) }),
  SETTINGS_UPDATE: (s, patch) => ({ ...s, settings: { ...s.settings, ...patch } }),
  UI_SET: (s, { key, value }) => ({ ...s, ui: { ...s.ui, [key]: value } })
};
'@
Write-File "src/utils/id.js" @'
export function genId(prefix) {
  return `${prefix}_${Math.random().toString(36).slice(2, 10)}`;
}
'@

Write-File "src/utils/format.js" @'
export function fmtWeight(g) {
  if (g >= 1000) return `${(g / 1000).toFixed(1)} kg`;
  return `${g} g`;
}

export function fmtMoney(n) {
  return `¥${Number(n).toFixed(2)}`;
}

export function fmtNum(n, digits = 1) {
  return Number(n).toFixed(digits);
}
'@

Write-File "src/utils/date.js" @'
export function formatDate(d) {
  const dt = new Date(d);
  return `${dt.getFullYear()}-${String(dt.getMonth() + 1).padStart(2, "0")}-${String(dt.getDate()).padStart(2, "0")}`;
}

export function daysLeft(expiryDate) {
  const ms = new Date(expiryDate).setHours(0, 0, 0, 0) - new Date().setHours(0, 0, 0, 0);
  return Math.ceil(ms / 86400000);
}

// 根据当前时间推断餐别
export function inferMealType() {
  const h = new Date().getHours();
  if (h < 10) return "早餐";
  if (h < 14) return "午餐";
  if (h < 18) return "下午茶";
  return "晚餐";
}

export function last7Days() {
  const arr = [];
  for (let i = 6; i >= 0; i--) {
    const d = new Date();
    d.setDate(d.getDate() - i);
    arr.push(formatDate(d));
  }
  return arr;
}
'@

Write-File "src/utils/image.js" @'
export function fileToBase64(file) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(reader.result);
    reader.onerror = reject;
    reader.readAsDataURL(file);
  });
}

export function compressImage(file, { maxSize = 1024, quality = 0.8 } = {}) {
  return new Promise((resolve, reject) => {
    const img = new Image();
    img.onload = () => {
      let { width, height } = img;
      if (width > maxSize || height > maxSize) {
        const ratio = Math.min(maxSize / width, maxSize / height);
        width = Math.round(width * ratio);
        height = Math.round(height * ratio);
      }
      const canvas = document.createElement("canvas");
      canvas.width = width;
      canvas.height = height;
      canvas.getContext("2d").drawImage(img, 0, 0, width, height);
      resolve(canvas.toDataURL("image/jpeg", quality));
    };
    img.onerror = reject;
    img.src = URL.createObjectURL(file);
  });
}
'@

Write-File "src/utils/motion.js" @'
// 轻量动效层：入场错峰、数字滚动、按钮水波纹、视图切换
// 约定：动画只做增强——不出现「必须等 JS 加类才可见」的元素，JS 失败时内容照常显示

const reduceMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches;

// 需要错峰入场的元素（同父级内按顺序递增延迟）
const STAGGER_SELECTORS = [
  ".card",
  ".stat-grid > .stat-card",
  ".mp-list > .mp-row",
  ".inv-item",
  ".chips > .chip",
  ".bar-chart .bar"
];

function applyStagger(root) {
  if (reduceMotion()) return;
  for (const sel of STAGGER_SELECTORS) {
    root.querySelectorAll(sel).forEach((el) => {
      if (el.dataset.fxIndex) return;
      const siblings = el.parentElement ? [...el.parentElement.children] : [el];
      const idx = Math.max(0, siblings.indexOf(el));
      el.style.setProperty("--i", String(Math.min(idx, 9)));
      el.dataset.fxIndex = "1";
    });
  }
}

// 数字滚动：元素文本已是最终值，动画从 0 递增到该值（失败即保留原值）
function countUp(el) {
  if (el.dataset.fxCounted) return;
  const target = Number(el.textContent.trim());
  if (!Number.isFinite(target)) return;
  el.dataset.fxCounted = "1";
  if (reduceMotion() || target === 0) return;

  const duration = 680;
  const start = performance.now();
  const tick = (now) => {
    const p = Math.min(1, (now - start) / duration);
    const eased = 1 - Math.pow(1 - p, 3);
    el.textContent = String(Math.round(target * eased));
    if (p < 1) requestAnimationFrame(tick);
  };
  el.textContent = "0";
  requestAnimationFrame(tick);
}

function enhance(root) {
  applyStagger(root);
  root.querySelectorAll(".stat-card .num").forEach(countUp);
}

// 水波纹：全局委托一次，按钮被按下时从指针位置扩散
let rippleInstalled = false;
function installRipple() {
  if (rippleInstalled) return;
  rippleInstalled = true;
  if (reduceMotion()) return;

  document.addEventListener("pointerdown", (e) => {
    const el = e.target.closest("button, .btn, .chip, .inv-op, .mp-back");
    if (!el || el.disabled) return;
    const rect = el.getBoundingClientRect();
    if (!rect.width) return;
    const size = Math.max(rect.width, rect.height) * 2;
    const dot = document.createElement("span");
    dot.className = "fx-ripple";
    dot.style.width = dot.style.height = `${size}px`;
    dot.style.left = `${e.clientX - rect.left - size / 2}px`;
    dot.style.top = `${e.clientY - rect.top - size / 2}px`;
    el.appendChild(dot);
    dot.addEventListener("animationend", () => dot.remove(), { once: true });
  });
}

// 视图切换：整块内容轻微上浮淡入（标签页切换时有连续感）
export function playViewEnter(view) {
  if (!view || reduceMotion() || typeof view.animate !== "function") return;
  view.animate(
    [
      { opacity: 0, transform: "translate3d(0, 10px, 0)" },
      { opacity: 1, transform: "translate3d(0, 0, 0)" }
    ],
    { duration: 340, easing: "cubic-bezier(0.25, 1, 0.5, 1)" }
  );
}

// 顶部品牌头：滚动后收窄并加深投影，让页面有「呼吸」感
function installHeaderScroll(header) {
  if (!header) return;
  let raf = 0;
  const sync = () => {
    header.classList.toggle("scrolled", window.scrollY > 8);
    raf = 0;
  };
  window.addEventListener(
    "scroll",
    () => {
      if (!raf) raf = requestAnimationFrame(sync);
    },
    { passive: true }
  );
  sync();
}

export function installMotion() {
  const view = document.getElementById("view");
  if (!view) return;
  installRipple();
  installHeaderScroll(document.querySelector(".app-header"));

  // 任何一次 innerHTML 重绘后自动补挂动效（模块内部重渲染也能生效）
  let raf = 0;
  const schedule = () => {
    if (raf) return;
    raf = requestAnimationFrame(() => {
      raf = 0;
      try {
        enhance(view);
      } catch {
        // 动效失败不影响内容
      }
    });
  };
  try {
    enhance(view);
    new MutationObserver(schedule).observe(view, { childList: true, subtree: true });
  } catch {
    // 环境不支持 MutationObserver 时退化为仅首屏动效
  }
}
'@

# ───────────────────────────── Services ─────────────────────────────
Write-File "src/utils/seasoning.js" @'
// 基础调料 / 常备辅料：厨房常备，不作为普通食材跟踪库存
// 判定规则：先归一化（去空格括号、去"适量/少许"等），再精确匹配；长度≥2 的词做包含匹配
// 单字词（盐/糖/油/醋/葱/姜/蒜）只精确匹配，避免"油菜""洋葱""糖果"误判
const BASIC_SEASONINGS = [
  "盐", "食盐", "糖", "白糖", "红糖", "冰糖", "砂糖", "麦芽糖",
  "酱油", "生抽", "老抽", "蚝油", "醋", "香醋", "陈醋", "白醋", "米醋", "醋精",
  "油", "食用油", "橄榄油", "菜籽油", "花生油", "玉米油", "香油", "芝麻油", "调和油", "猪油",
  "料酒", "黄酒", "白酒", "淀粉", "生粉",
  "花椒", "花椒粉", "胡椒", "胡椒粉", "黑胡椒", "白胡椒",
  "味精", "鸡精", "鸡粉", "孜然", "孜然粉", "五香粉", "辣椒粉", "辣椒面",
  "十三香", "咖喱粉", "咖喱", "干辣椒", "八角", "桂皮", "香叶", "陈皮",
  "葱", "大葱", "小葱", "香葱", "葱花", "姜", "生姜", "老姜", "蒜", "大蒜", "蒜瓣", "蒜头", "蒜末",
  "豆瓣酱", "甜面酱", "黄豆酱", "番茄酱", "番茄沙司", "辣椒酱", "老干妈", "沙茶酱", "拌饭酱", "腐乳",
  "蜂蜜", "白芝麻", "黑芝麻", "熟芝麻"
];

export function isBasicSeasoning(name) {
  if (!name) return false;
  const n = String(name)
    .replace(/[\s（）()【】\[\]]/g, "")
    .replace(/(适量|少许|少量|一点|若干|一些)$/g, "");
  if (!n) return false;
  if (BASIC_SEASONINGS.includes(n)) return true;
  return BASIC_SEASONINGS.some((w) => w.length >= 2 && n.includes(w));
}
'@

Write-File "src/services/authService.js" @'
// 账号接口封装：token 存在 localStorage，请求带 Authorization: Bearer <token>
const TOKEN_KEY = "sgzc:token";
const GUEST_KEY = "sgzc:guest";

let token = "";
try {
  token = localStorage.getItem(TOKEN_KEY) || "";
} catch (e) {
  token = "";
}

async function api(path, { method = "GET", body, auth = true, timeout = 15000 } = {}) {
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), timeout);
  try {
    const headers = { "Content-Type": "application/json" };
    if (auth && token) headers.Authorization = "Bearer " + token;
    const res = await fetch(path, {
      method,
      headers,
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: ctrl.signal
    });
    let data = null;
    try {
      data = await res.json();
    } catch (e) {
      data = null;
    }
    if (!res.ok) {
      const err = new Error((data && data.message) || `请求失败 (${res.status})`);
      err.code = (data && data.code) || "HTTP_" + res.status;
      err.status = res.status;
      throw err;
    }
    return data || {};
  } finally {
    clearTimeout(timer);
  }
}

export const authService = {
  getToken: () => token,
  hasToken: () => !!token,

  // 游客模式：不登录，只用本机缓存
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
    const d = await api("/api/auth/register", { method: "POST", body: { username, password }, auth: false });
    this.setToken(d.token);
    this.setGuest(false);
    return d.user;
  },

  async login(username, password) {
    const d = await api("/api/auth/login", { method: "POST", body: { username, password }, auth: false });
    this.setToken(d.token);
    this.setGuest(false);
    return d.user;
  },

  async me() {
    const d = await api("/api/auth/me");
    return d.user;
  },

  async logout() {
    try {
      await api("/api/auth/logout", { method: "POST" });
    } catch (e) {
      /* token 已失效时也继续本地清理 */
    }
    this.clearToken();
  },

  async deleteAccount() {
    await api("/api/auth/account", { method: "DELETE" });
    this.clearToken();
  },

  async fetchState() {
    const d = await api("/api/state");
    return d.state || {};
  },

  saveState(state) {
    return api("/api/state", { method: "PUT", body: state });
  }
};
'@

Write-File "src/services/http.js" @'
import { CONFIG } from "../config.js";

export class AppError extends Error {
  constructor(code, message, details) {
    super(message);
    this.code = code;
    this.details = details;
  }
}

async function request(url, options = {}) {
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), options.timeout || CONFIG.REQUEST_TIMEOUT);
  try {
    const res = await fetch(url, { ...options, signal: ctrl.signal });
    if (!res.ok) throw new AppError("HTTP_" + res.status, `请求失败 (${res.status})`);
    const ct = res.headers.get("content-type") || "";
    return ct.includes("application/json") ? res.json() : res.text();
  } finally {
    clearTimeout(timer);
  }
}

export const http = {
  get: (url, opts) => request(url, { ...opts, method: "GET" }),
  post: (url, body, opts) => request(url, { ...opts, method: "POST", headers: { "Content-Type": "application/json", ...(opts?.headers || {}) }, body: JSON.stringify(body) })
};
'@

Write-File "src/services/glmService.js" @'
import { CONFIG } from "../config.js";
import { http, AppError } from "./http.js";
import { isBasicSeasoning } from "../utils/seasoning.js";

// API Key 由后端代理注入，前端不再持有 Key，请求统一走 /api/glm/*

const SCENE_LABEL = {
  fatLoss: "减脂期，要求低卡高蛋白",
  examWeek: "考试周，要求省时省力、扛饿补脑",
  dorm: "宿舍党，器具受限、小份量、速食",
  onePerson: "一人食，不浪费、有花样"
};

export function buildPrompt(scene, budget = 0, exclude = [], candidates = []) {
  const budgetRule = budget > 0
    ? `预算：每道菜的食材成本控制在 ${budget} 元以内，优先选择当季、便宜的食材，避免高价食材。`
    : "预算：不限制价格，但以家常食材为主。";
  const excludeRule = exclude.length
    ? `用户此前已看过这些菜（本次全部避开，不要近义换名重复）：${exclude.slice(0, 20).join("、")}。`
    : "";
  const candidateRule = candidates.length
    ? `只能从以下有真实做法的家常菜中挑选，菜名保持一致，不得发明候选之外的菜：${candidates.slice(0, 120).join("、")}。`
    : "";
  return [
    `你是专业营养师与厨师。用户上传了冰箱/食材照片，场景为：${SCENE_LABEL[scene] || "日常"}。`,
    budgetRule,
    excludeRule,
    candidateRule,
    "请先识别照片中的食材，再基于这些食材推荐菜谱。",
    "严格只输出一个 JSON 对象，不要输出任何 JSON 之外的文字，结构如下：",
    "{",
    '  "detectedIngredients": ["食材1", "食材2"],   // 你从照片中识别到的食材清单，需准确',
    '  "recipes": [',
    "    {",
    '      "name": "菜名", "reason": "推荐理由", "cookTime": 15,',
    '      "difficulty": "easy", "calories": 300, "protein": 20,',
    '      "tags": ["家常", "快手"],',
    '      "ingredients": [{"name": "西红柿", "amount": 2, "unit": "个", "owned": true}],',
    '      "steps": ["步骤1", "步骤2"]',
    "    }",
    "  ]",
    "}",
    "difficulty 只能是 easy / medium / hard；recipes 恰好 4 个。",
    "菜名要短：不超过 6 个汉字，只体现主要食材 + 做法（如「番茄炒蛋」「醋溜土豆丝」）；不要罗列全部食材，不要用「｜」、顿号或加长修饰拼接标题。",
    "同一批 4 道菜的烹饪方式必须分散：炒、蒸煮、炖汤、烤、凉拌等，同类最多 1 道；绝对不要 4 道都是汤羹或都是烤箱菜。",
    "前 3 道必须只用照片中已有的食材；第 4 道是「混搭创意菜」：在已有食材基础上，额外加入 1-2 种照片中没有、需要另外购买的常见食材，让菜品更完整。",
    "每个 ingredient 必须带 owned 字段：true 表示冰箱里已有，false 表示需要另外购买。前 3 道全部为 true；第 4 道至少 1 项为 false。",
    "请尽力识别照片中所有可见食材，即使模糊也给出最可能的名称，detectedIngredients 至少列出 1 项。",
    "为控制篇幅（输出上限有限）：每道菜的 steps 只给 3 步、每步不超过 15 字；reason 不超过 20 字；tags 最多 2 个；ingredients 只列主料与主要配菜，不要列盐、糖、酱油、醋、油等基础调料。"
  ].join("\n");
}

// 识别库存：传图返回食材清单（供拍照入库确认）
// 注意：prompt 风格对齐 buildPrompt（荐菜页已验证能识别真实照片），
// 更积极引导模型输出，避免"若无法识别返回空数组"的消极暗示
export function buildInventoryPrompt() {
  return [
    "你是食材识别助手。用户上传了冰箱 / 食材照片。",
    "请尽可能多地识别照片中能看到的每一种食材。哪怕模糊也要尽力识别出名称。",
    "严格只输出一个 JSON 对象，不要输出任何 JSON 之外的文字：",
    "{",
    '  "items": [',
    "    {",
    '      "name": "食材的中文名称，如西红柿",',
    '      "quantity": 1,',
    '      "unit": "单位，如 个/斤/盒/袋；不确定填空字符串",',
    '      "category": "分类，蔬菜/肉蛋/水果/主食/调料/其他",',
    '      "storage": "fridge(冷藏)/freezer(冷冻)/pantry(常温)",',
    '      "expiryDays": 3,',
    '      "approxValue": 150,',
    '      "approxUnit": "g"',
    "    }",
    "  ]",
    "}",
    "规则：",
    "- quantity 为你对照片中该食材数量的估算（数字，至少 1）。",
    "- expiryDays 为该食材通常可保存的天数：叶菜 3-5、根茎 7-14、肉蛋 3-7、调料 30+。",
    "- storage 默认 fridge；category 不确定写 其他；unit 不确定写空字符串。",
    "- approxValue + approxUnit：该食材 1 份的大致重量/体积。approxUnit 只能是 g(克)、ml(毫升) 或 count(计数)。",
    "  · 计数类（鸡蛋/西红柿/苹果/黄瓜 → 单个重量用 g）：西红柿 1个≈150g，鸡蛋 1个≈50g，黄瓜 1根≈200g。",
    "  · 包装类（牛奶/酸奶/酱油 → 按常见整份）：牛奶 1袋≈250ml，鸡蛋 1盒≈12个(count)，盐 1袋≈500g。",
    "  · 液体按 ml、固体/粉末按 g、天然计数（个/只/根/盒）优先 g 表示单个重量，实在只有包装份才用 count。",
    "- 不要输出基础调料 / 常备辅料（盐、糖、酱油、生抽、老抽、醋、食用油、料酒、淀粉、花椒、胡椒、味精、鸡精、葱姜蒜、豆瓣酱等），它们属于厨房常备，不需要记录库存。",
    "- 请务必返回至少 1 项，不要返回空数组。"
  ].join("\n");
}

// 解析模型返回的 JSON 对象：{ detectedIngredients, recipes }
// 容错：直接解析 → 去 markdown 围栏 → 括号平衡截取（模型可能多输出 } 或尾随文字）
function balancedJSON(text) {
  const s = text.indexOf("{");
  if (s < 0) return null;
  let depth = 0, inStr = false, esc = false;
  for (let i = s; i < text.length; i++) {
    const ch = text[i];
    if (inStr) {
      if (esc) esc = false;
      else if (ch === "\\") esc = true;
      else if (ch === '"') inStr = false;
      continue;
    }
    if (ch === '"') { inStr = true; continue; }
    if (ch === "{") depth++;
    else if (ch === "}") {
      depth--;
      if (depth === 0) return text.slice(s, i + 1);
    }
  }
  return null;
}

function tryParseJSON(text) {
  if (!text) return null;
  try { return JSON.parse(text); } catch (e) {}
  const stripped = text.replace(/```json/gi, "").replace(/```/g, "").trim();
  try { return JSON.parse(stripped); } catch (e) {}
  // 从首个 { 起做括号配对，截取第一个完整对象（丢弃尾部多余的 } 或文字）
  const frag = balancedJSON(stripped);
  if (frag) {
    try { return JSON.parse(frag); } catch (e) {}
  }
  return null;
}

export function parseRecipes(text) {
  try {
    const obj = tryParseJSON(text);
    if (!obj) return { detectedIngredients: [], recipes: [] };
    const detected = Array.isArray(obj?.detectedIngredients) ? obj.detectedIngredients : [];
    const arr = Array.isArray(obj?.recipes) ? obj.recipes : [];
    return { detectedIngredients: detected, recipes: arr.map(validateRecipe).filter(Boolean) };
  } catch (e) {
    return { detectedIngredients: [], recipes: [] };
  }
}

// 归一化 approxUnit 同义词 → g / ml / count
function normalizeApproxUnit(u) {
  if (!u) return "";
  const s = String(u).trim().toLowerCase();
  if (["g", "克", "gm", "gram", "grams"].includes(s)) return "g";
  if (["ml", "毫升", "milliliter", "milliliters"].includes(s)) return "ml";
  if (["count", "个", "只", "根", "条", "粒", "片", "块"].includes(s)) return "count";
  return "";
}

// 归一化库存识别项：字段缺失时兜底，数量转数字
function normalizeInventoryItem(x) {
  if (!x || !x.name) return null;
  // 基础调料 / 常备辅料不入库存（前端兜底过滤，避免模型未遵守 prompt）
  if (isBasicSeasoning(x.name)) return null;
  const qty = Number(x.quantity);
  // approxValue: AI 可能不给（旧 prompt 没有），不给就为 null 让用户手动补
  const av = Number(x.approxValue);
  const au = normalizeApproxUnit(x.approxUnit);
  return {
    name: String(x.name).trim(),
    quantity: Number.isFinite(qty) && qty > 0 ? qty : 1,
    unit: x.unit ? String(x.unit).trim() : "",
    category: x.category ? String(x.category).trim() : "其他",
    storage: ["fridge", "freezer", "pantry"].includes(x.storage) ? x.storage : "fridge",
    expiryDays: Number.isFinite(Number(x.expiryDays)) ? Math.max(1, Math.round(Number(x.expiryDays))) : 3,
    approxValue: Number.isFinite(av) && av > 0 ? av : null,
    approxUnit: au
  };
}

// 解析识别库存返回的 JSON：{ items: [...] }
export function parseInventory(text) {
  try {
    const cleaned = text.replace(/```json/gi, "").replace(/```/g, "").trim();
    const obj = JSON.parse(cleaned);
    const arr = Array.isArray(obj?.items) ? obj.items : [];
    return { items: arr.map(normalizeInventoryItem).filter(Boolean) };
  } catch (e) {
    return { items: [] };
  }
}

// 归一化食材项：兼容 AI 返回 ["西红柿","鸡蛋"] 或 [{name,amount,unit}] 两种形态，
// 统一成 {name, amount, unit}，供「食材用量 / 采购缺口」链路消费
function normalizeIngredient(x) {
  if (typeof x === "string") return x.trim() ? { name: x.trim(), amount: 1, unit: "" } : null;
  if (x && x.name) {
    const out = { name: String(x.name), amount: Number(x.amount) || 0, unit: x.unit || "" };
    // owned：食材是否已在用户冰箱里（第 4 道混搭菜会同时包含 true / false）
    if (typeof x.owned === "boolean") out.owned = x.owned;
    return out;
  }
  return null;
}

export function validateRecipe(obj) {
  if (!obj || !obj.name) return null;
  return {
    id: "rcp_" + Math.random().toString(36).slice(2, 8),
    name: obj.name,
    scene: obj.scene || "",
    reason: obj.reason || "",
    cookTime: obj.cookTime || 15,
    difficulty: obj.difficulty || "medium",
    calories: obj.calories || 0,
    protein: obj.protein || 0,
    tags: obj.tags || [],
    ingredients: Array.isArray(obj.ingredients) ? obj.ingredients.map(normalizeIngredient).filter(Boolean) : [],
    steps: Array.isArray(obj.steps) ? obj.steps.map((s) => String(s)).filter(Boolean) : [],
    source: "glm4v",
    createdAt: Date.now()
  };
}

// 统一错误类型，便于前端给出可解释提示
export function errorMessage(type) {
  const map = {
    NO_API_KEY: "后端尚未配置 API Key，请联系管理员在服务端 .env 中填写 GLM_API_KEY。",
    NO_IMAGE: "请先上传一张清晰的冰箱 / 食材照片。",
    IMAGE_TOO_LARGE: "图片过大，请压缩后重传（建议 ≤10MB）。",
    HTTP_401: "API Key 无效或已过期，请检查后重试。",
    HTTP_400: "请求参数未被模型接受（如输出长度超限），请重试一次。",
    HTTP_429: "请求过于频繁，请稍等片刻再试。",
    NETWORK: "网络请求失败，请检查网络连接后重试。",
    EMPTY_RESULT: "AI 未能识别出食材，请上传更清晰的照片。",
    PARSE_FAILED: "AI 返回内容解析失败，请重试。",
    UNKNOWN: "识别失败，请稍后重试。"
  };
  return map[type] || map.UNKNOWN;
}

export async function recommend({ imageBase64, scene, budget = 0, extra = "", exclude = [], candidates = [] }) {
  const imgBytes = imageBase64 ? Math.round((imageBase64.length * 3) / 4) : 0;

  // 前置校验：可解释失败，不静默走 fallback（Key 由后端保证，前端不校验）
  if (!imageBase64) return { ok: false, error: { type: "NO_IMAGE", message: errorMessage("NO_IMAGE") } };

  const body = {
    model: CONFIG.GLM_MODEL,
    messages: [
      { role: "system", content: buildPrompt(scene, budget, exclude, candidates) + (extra ? "\n补充：" + extra : "") },
      { role: "user", content: [{ type: "image_url", image_url: { url: imageBase64 } }] }
    ],
    // glm-4v 的 max_tokens 上限为 2048，超出会返回 400
    temperature: 0.4,
    max_tokens: 2048
  };

  try {
    console.info("[glm] recommend start", { scene, imageBytes: imgBytes });
    const res = await http.post(CONFIG.GLM_API_BASE + "/chat/completions", body);
    const text = res?.choices?.[0]?.message?.content || "";
    console.info("[glm] response received", { hasContent: !!text, contentLen: text.length });

    const { detectedIngredients, recipes } = parseRecipes(text);
    console.info("[glm] parsed", { detectedCount: detectedIngredients.length, recipeCount: recipes.length });

    if (recipes.length === 0) {
      return { ok: false, error: { type: detectedIngredients.length ? "PARSE_FAILED" : "EMPTY_RESULT", message: errorMessage(detectedIngredients.length ? "PARSE_FAILED" : "EMPTY_RESULT") } };
    }
    return { ok: true, recipes, detectedIngredients };
  } catch (e) {
    console.warn("[glm] recommend failed", { code: e?.code, message: e?.message });
    let type = "UNKNOWN";
    if (e instanceof AppError) {
      if (e.code === "HTTP_503") type = "NO_API_KEY";
      else if (e.code === "HTTP_401") type = "HTTP_401";
      else type = e.code; // 保留 HTTP_400 / HTTP_429 等，便于定位真实原因
    } else if (e?.name === "AbortError") {
      type = "NETWORK";
    }
    return { ok: false, error: { type, message: errorMessage(type) } };
  }
}

// 拍照识别库存：传图返回食材清单（先确认再入库）
export async function recognizeInventory({ imageBase64 }) {
  const imgBytes = imageBase64 ? Math.round((imageBase64.length * 3) / 4) : 0;
  if (!imageBase64) return { ok: false, error: { type: "NO_IMAGE", message: errorMessage("NO_IMAGE") } };

  const body = {
    model: CONFIG.GLM_MODEL,
    messages: [
      { role: "system", content: buildInventoryPrompt() },
      { role: "user", content: [{ type: "image_url", image_url: { url: imageBase64 } }] }
    ],
    temperature: 0.3,
    max_tokens: 2048
  };

  try {
    console.info("[glm] recognizeInventory start", { imageBytes: imgBytes });
    const res = await http.post(CONFIG.GLM_API_BASE + "/chat/completions", body);
    const text = res?.choices?.[0]?.message?.content || "";
    console.info("[glm] recognizeInventory response", { hasContent: !!text, contentLen: text.length });

    const { items } = parseInventory(text);
    console.info("[glm] recognizeInventory parsed", { itemCount: items.length });

    if (items.length === 0) {
      return { ok: false, error: { type: "EMPTY_RESULT", message: errorMessage("EMPTY_RESULT") } };
    }
    return { ok: true, items };
  } catch (e) {
    console.warn("[glm] recognizeInventory failed", { code: e?.code, message: e?.message });
    let type = "UNKNOWN";
    if (e instanceof AppError) {
      if (e.code === "HTTP_503") type = "NO_API_KEY";
      else if (e.code === "HTTP_401") type = "HTTP_401";
      else type = e.code; // 保留 HTTP_400 / HTTP_429 等，便于定位真实原因
    } else if (e?.name === "AbortError") {
      type = "NETWORK";
    }
    return { ok: false, error: { type, message: errorMessage(type) } };
  }
}

// 换一批：沿用上一轮识别出的食材，纯文本再推荐（不重复识别图片）
export function buildVariationPrompt({ ingredients, exclude = [], scene, budget = 0, focus = "", candidates = [] }) {
  const budgetRule = budget > 0
    ? `预算：每道菜的食材成本控制在 ${budget} 元以内。`
    : "预算：不限制价格，以家常食材为主。";
  const excludeRule = exclude.length
    ? `已推荐过以下菜（请全部避开）：${exclude.slice(0, 20).join("、")}。不要用近义换名重复（例如「番茄炒蛋」与「西红柿炒鸡蛋」视为同一道）。`
    : "请推荐 4 道菜。";
  const focusRule = focus
    ? `本批请侧重：${focus}（若现有食材不适合可忽略此项）。不要 4 道都是同一种做法，汤羹和烤箱菜各最多 1 道。`
    : "";
  const candidateRule = candidates.length
    ? `只能从以下有真实做法的家常菜中挑选，菜名保持一致，不得发明候选之外的菜：${candidates.slice(0, 120).join("、")}。`
    : "";
  return [
    `你是专业营养师与厨师。用户冰箱现有食材：${ingredients.join("、")}。`,
    `场景：${SCENE_LABEL[scene] || "日常"}。`,
    budgetRule,
    excludeRule,
    focusRule,
    candidateRule,
    "第 1-3 道只用现有食材；第 4 道是「混搭创意菜」：在现有食材基础上，额外加入 1-2 种现有食材列表里没有、需要另购的常见食材。",
    "每个 ingredient 必须带 owned 字段：true 表示冰箱里已有，false 表示需要另外购买。前 3 道全部为 true；第 4 道至少 1 项为 false。",
    "这几道菜之间也要有明显差异：主料不同，烹饪方式至少 2 种（炒 / 蒸 / 煮 / 凉拌 / 烤 / 炖）。",
    "同一批里汤羹最多 1 道、烤箱类最多 1 道，绝对不要整批都是汤或都是烤箱菜。",
    "菜名要短：不超过 6 个汉字，只体现主要食材 + 做法；不要罗列全部食材，不要用「｜」、顿号或加长修饰拼接标题。",
    "严格只输出一个 JSON 对象，不要输出任何 JSON 之外的文字：",
    '{"recipes":[{"name":"菜名","reason":"理由","cookTime":15,"difficulty":"easy","calories":300,"protein":20,"tags":["家常"],"ingredients":[{"name":"西红柿","amount":2,"unit":"个","owned":true}],"steps":["步骤1","步骤2"]}]}',
    "difficulty 只能是 easy / medium / hard；recipes 恰好 4 个；每道菜 steps 只给 3 步、每步不超过 15 字；reason 不超过 20 字；tags 最多 2 个；ingredients 只列主料与配菜，不列基础调料。"
  ].filter(Boolean).join("\n");
}

export async function recommendFromIngredients({ ingredients = [], exclude = [], scene = "", budget = 0, focus = "", candidates = [] }) {
  if (!ingredients.length) {
    return { ok: false, error: { type: "EMPTY_RESULT", message: "缺少食材信息，请重新上传照片。" } };
  }
  const body = {
    model: CONFIG.GLM_MODEL,
    messages: [
      { role: "system", content: buildVariationPrompt({ ingredients, exclude, scene, budget, focus, candidates }) },
      { role: "user", content: "请推荐。" }
    ],
    // 提高温度以增加批次间的多样性（max_tokens 仍受 glm-4v 上限 2048 约束）
    temperature: 0.85,
    max_tokens: 2048
  };
  try {
    console.info("[glm] recommendFromIngredients start", { ingredientCount: ingredients.length, excludeCount: exclude.length });
    const res = await http.post(CONFIG.GLM_API_BASE + "/chat/completions", body);
    const text = res?.choices?.[0]?.message?.content || "";
    const { recipes } = parseRecipes(text);
    if (!recipes.length) {
      return { ok: false, error: { type: "PARSE_FAILED", message: errorMessage("PARSE_FAILED") } };
    }
    // 带回原食材，保证下一次「换一批」仍能复用
    return { ok: true, recipes, detectedIngredients: ingredients };
  } catch (e) {
    console.warn("[glm] recommendFromIngredients failed", { code: e?.code, message: e?.message });
    let type = "UNKNOWN";
    if (e instanceof AppError) {
      if (e.code === "HTTP_503") type = "NO_API_KEY";
      else if (e.code === "HTTP_401") type = "HTTP_401";
      else type = e.code; // 保留 HTTP_400 / HTTP_429 等，便于定位真实原因
    } else if (e?.name === "AbortError") {
      type = "NETWORK";
    }
    return { ok: false, error: { type, message: errorMessage(type) } };
  }
}

// 按当前库存反推能做的菜（纯文本，不需要图片）
export function buildInventoryRecipePrompt(names) {
  return [
    "你是专业营养师与厨师。用户厨房现有食材：" + names.join("、") + "。",
    "请基于这些食材推荐 3 道现在就能做的家常菜，尽量只用现有食材；确实需要少量补充也可接受。",
    "严格只输出一个 JSON 对象，不要输出任何 JSON 之外的文字：",
    "{",
    '  "recipes": [',
    "    {",
    '      "name": "菜名", "reason": "为什么适合现在做", "cookTime": 15,',
    '      "difficulty": "easy", "calories": 300, "protein": 20,',
    '      "tags": ["家常", "快手"],',
    '      "ingredients": [{"name": "西红柿", "amount": 2, "unit": "个"}],',
    '      "steps": ["步骤1", "步骤2"]',
    "    }",
    "  ]",
    "}",
    "difficulty 只能是 easy / medium / hard；recipes 恰好 3 个。",
    "ingredients 只列主料和主要配菜，不要列基础调料（盐、糖、酱油、醋、油、料酒、葱姜蒜等）。"
  ].join("\n");
}

export async function recommendFromInventory({ names }) {
  if (!names || !names.length) {
    return { ok: false, error: { type: "EMPTY_RESULT", message: "库存为空，先入库一些食材吧。" } };
  }
  const body = {
    model: CONFIG.GLM_MODEL,
    messages: [
      { role: "system", content: buildInventoryRecipePrompt(names) },
      { role: "user", content: "请推荐。" }
    ],
    temperature: 0.4,
    max_tokens: 2048
  };
  try {
    console.info("[glm] recommendFromInventory start", { itemCount: names.length });
    const res = await http.post(CONFIG.GLM_API_BASE + "/chat/completions", body);
    const text = res?.choices?.[0]?.message?.content || "";
    const { recipes } = parseRecipes(text);
    console.info("[glm] recommendFromInventory parsed", { recipeCount: recipes.length });
    if (!recipes.length) {
      return { ok: false, error: { type: "EMPTY_RESULT", message: errorMessage("EMPTY_RESULT") } };
    }
    return { ok: true, recipes };
  } catch (e) {
    console.warn("[glm] recommendFromInventory failed", { code: e?.code, message: e?.message });
    let type = "UNKNOWN";
    if (e instanceof AppError) {
      if (e.code === "HTTP_503") type = "NO_API_KEY";
      else if (e.code === "HTTP_401") type = "HTTP_401";
      else type = e.code; // 保留 HTTP_400 / HTTP_429 等，便于定位真实原因
    } else if (e?.name === "AbortError") {
      type = "NETWORK";
    }
    return { ok: false, error: { type, message: errorMessage(type) } };
  }
}
'@
Write-File "src/services/purchaseService.js" @'
import { costOf } from "./priceService.js";
import { isBasicSeasoning } from "../utils/seasoning.js";

// 单位同义词归一化 → { value(数), unit: 'g' | 'ml' | 'count' | null }
// null 表示无法换算（完全陌生的单位）
function normalizeToBase(value, unit) {
  if (!Number.isFinite(value) || value <= 0) return null;
  const u = (unit || "").trim().toLowerCase();
  // 体积类 → 近似换算（液体密度 ≈ 1g/ml）
  if (["ml", "毫升", "milliliter", "milliliters"].includes(u)) return { value, unit: "ml" };
  if (["l", "升", "liter", "liters"].includes(u)) return { value: value * 1000, unit: "ml" };
  if (["m³", "立方米"].includes(u)) return { value: value * 1_000_000, unit: "ml" };
  // 重量类 → g
  if (["g", "克", "gm", "gram", "grams"].includes(u)) return { value, unit: "g" };
  if (["kg", "千克", "公斤"].includes(u)) return { value: value * 1000, unit: "g" };
  if (["斤", "市斤"].includes(u)) return { value: value * 500, unit: "g" };
  if (["两"].includes(u)) return { value: value * 50, unit: "g" };
  if (["盎司", "oz"].includes(u)) return { value: value * 28.35, unit: "g" };
  if (["磅", "lb", "lbs"].includes(u)) return { value: value * 453.59, unit: "g" };
  // 计数类
  if (["count", "个", "只", "根", "条", "粒", "片", "块", "瓶", "袋", "盒", "包", "罐", "听"].includes(u))
    return { value, unit: "count" };
  // 空单位或未知 → null（无法换算）
  return null;
}

// 计算库存缺口：优先用 approxValue 统一到同一基准做差
export function computeGaps(needed, inventory) {
  // 按 name 聚合库存（同名食材可能有多条，如分别在不同位置）
  const invByName = new Map();
  for (const item of inventory) {
    if (!item.name) continue;
    const arr = invByName.get(item.name) || [];
    arr.push(item);
    invByName.set(item.name, arr);
  }

  return needed
    // 基础调料属于厨房常备，不参与采购缺口（菜谱里的"盐适量/油少许"等）
    .filter((n) => !isBasicSeasoning(n.name))
    .map((n) => {
      const same = invByName.get(n.name) || [];
      const totalCount = same.reduce((s, i) => s + (i.quantity || 0), 0);

      // === 菜谱需求量换算到基准 ===
      const needBase = normalizeToBase(n.amount, n.unit);

      // === 库存持有量换算到基准 ===
      // 优先用 approxValue（每份估算重/体积），否则 fallback 到 item.unit 的数量换算
      let haveCountable = 0; // count 类直接累加数量
      let haveGrams = 0;    // g/ml 类累加换算值
      let haveUnknown = 0;  // 无法换算时的原始数量
      let haveBaseKind = null; // "g" | "ml" | "count" | null

      for (const item of same) {
        const qty = item.quantity || 0;
        let base = null;
        if (item.approxValue && item.approxUnit) {
          base = normalizeToBase(qty * item.approxValue, item.approxUnit);
        } else {
          base = normalizeToBase(qty, item.unit);
        }
        if (!base) {
          haveUnknown += qty;
          continue;
        }
        if (base.unit === "g" || base.unit === "ml") {
          haveGrams += base.value;
          haveBaseKind = base.unit; // g 和 ml 是两种不同基准，下面处理
        } else if (base.unit === "count") {
          haveCountable += base.value;
          haveBaseKind = "count";
        }
      }

      // === 缺口计算 ===
      let gapAmount, gapUnit, note = "";

      if (needBase) {
        // 菜谱有明确基准
        if (needBase.unit === "g" || needBase.unit === "ml") {
          // 菜谱要的是克/毫升
          if (haveBaseKind === needBase.unit) {
            // 库存也在同一基准（都 g 或都 ml）→ 直接比
            gapAmount = Math.max(0, needBase.value - haveGrams);
            gapUnit = needBase.unit;
          } else if (haveBaseKind === null && haveUnknown > 0) {
            // 库存完全没有 approx / 无法换算 → 只能按数量比（最粗的 fallback）
            gapAmount = Math.max(0, needBase.value - haveUnknown);
            gapUnit = n.unit;
            note = "（单位不可比，按数量估算）";
          } else {
            // 库存是 count 或另一基准 → 用菜谱名去 costOf 兜底（缺口数量直接用 amount）
            gapAmount = Math.max(0, n.amount - totalCount);
            gapUnit = n.unit;
          }
        } else if (needBase.unit === "count") {
          // 菜谱要的是计数
          if (haveBaseKind === "count" || haveUnknown > 0) {
            gapAmount = Math.max(0, needBase.value - (haveCountable + haveUnknown));
            gapUnit = n.unit;
          } else if (haveBaseKind === "g" || haveBaseKind === "ml") {
            // 库存是重量/体积、菜谱要计数 → 只能估算（保留 note）
            gapAmount = Math.max(0, needBase.value - totalCount);
            gapUnit = n.unit;
            note = "（按数量估算）";
          }
        }
      } else {
        // 菜谱也没有基准 → 直接原始数量比
        gapAmount = Math.max(0, (n.amount || 0) - totalCount);
        gapUnit = n.unit;
      }

      // gapAmount 太小（如 <0.1 克）跳过，避免无意义结果
      if (gapAmount < 0.1) return null;

      return {
        name: n.name,
        needAmount: n.amount,
        needUnit: n.unit,
        haveAmount: totalCount,
        haveGrams,
        gapAmount: Math.round(gapAmount * 10) / 10,
        gapUnit,
        estPrice: costOf(n.name, gapAmount, gapUnit),
        note
      };
    })
    .filter((g) => g !== null && g.gapAmount > 0);
}

export function buildPurchasePlan({ scene, budget, gaps, priceData = [] }) {
  const priority = { dorm: ["即食", "快手"], weekend: ["耐储", "主食"] };
  const items = gaps.map((g) => ({ ...g, price: g.estPrice, source: "建议采购" }));
  let total = items.reduce((s, i) => s + i.price, 0);
  while (total > budget && items.length) {
    items.pop();
    total = items.reduce((s, i) => s + i.price, 0);
  }
  return { totalCost: Number(total.toFixed(2)), withinBudget: total <= budget, items, suggestions: priority[scene] || [] };
}
'@

Write-File "src/services/resaleService.js" @'
import { fmtMoney } from "../utils/format.js";

export function suggestPrice(purchasePrice, daysLeft) {
  const rate = daysLeft <= 2 ? 0.5 : daysLeft <= 5 ? 0.7 : 0.9;
  return Number((purchasePrice * rate).toFixed(2));
}

export function generateCopy({ items, channel = "xianyu" }) {
  const lines = items.map((i) => `${i.amount}${i.unit} ${i.name}（${i.daysLeft} 天后到期）`);
  const total = items.reduce((s, i) => s + suggestPrice(i.purchasePrice || 0, i.daysLeft), 0);
  const head = channel === "group" ? "【校园拼单·临期转手】" : "【临期转手·低价出】";
  return `${head}\n${lines.join("、")}\n合计约 ${fmtMoney(total)}，宿舍自取～`;
}
'@

Write-File "src/services/priceService.js" @'
import { priceInfo } from "../data/foodPrices.js";

// 按数量 + 单位估算花费：g / ml 先换算成斤，其余按表内单位直接相乘
// 单价取多平台（叮咚买菜 / 盒马鲜生 / 美团买菜 / 菜市场）参考价的均值
export function costOf(name, amount, unit) {
  const info = priceInfo(name);
  let qty = Number(amount) || 0;
  const u = String(unit || "").trim();
  if (/^(g|克|ml|毫升)$/i.test(u)) qty = qty / 500;
  return Math.round(info.avg * qty * 10) / 10;
}
'@

Write-File "src/services/nutritionService.js" @'
import foodComposition from "../data/foodComposition.json" assert { type: "json" };
import carbonFactors from "../data/carbonFactors.json" assert { type: "json" };

export function lookupFood(name) {
  return foodComposition.find((f) => f.name === name) || foodComposition.find((f) => name.includes(f.name) || f.name.includes(name));
}

export function computeCarbon(name, amountKg, wastedKg = 0) {
  const factor = carbonFactors.find((c) => c.name === name) || { productionFactor: 2, wasteFactor: 0.5, source: "默认系数" };
  const carbon = amountKg * factor.productionFactor + wastedKg * factor.wasteFactor;
  return { carbon: Number(carbon.toFixed(3)), factors: { source: factor.source, carbonFactor: factor.productionFactor, carbonFactorSource: "发布排放系数" } };
}

export function computeMeal(items) {
  const out = [];
  let total = { calories: 0, protein: 0, carbon: 0 };
  items.forEach(({ name, amount, unit }) => {
    const food = lookupFood(name);
    const gram = unit === "g" ? amount : (food ? amount * 100 : amount * 100);
    const calories = food ? Number(((food.caloriesPer100g * gram) / 100).toFixed(1)) : 0;
    const protein = food ? Number(((food.proteinPer100g * gram) / 100).toFixed(1)) : 0;
    const { carbon, factors } = computeCarbon(name, gram / 1000, 0);
    out.push({ name, amount, unit, calories, protein, carbon, factors: { ...factors, nutritionSource: food?.source || "未匹配成分表" } });
    total.calories += calories;
    total.protein += protein;
    total.carbon += carbon;
  });
  return { total, items: out };
}

export function carbonRank(nutritionLog, topN = 5) {
  return [...nutritionLog]
    .map((r) => ({ mealName: r.mealName || r.diaryId, carbon: r.total?.carbon || 0 }))
    .sort((a, b) => b.carbon - a.carbon)
    .slice(0, topN);
}
'@

# ───────────────────────────── 数据 ─────────────────────────────
Write-File "src/data/foodComposition.json" @'
[
  { "name": "西红柿", "category": "veg", "edibleRatio": 0.97, "caloriesPer100g": 20, "proteinPer100g": 0.9, "source": "中国食物成分表（第6版）" },
  { "name": "鸡蛋", "category": "protein", "edibleRatio": 0.88, "caloriesPer100g": 144, "proteinPer100g": 13.3, "source": "中国食物成分表（第6版）" },
  { "name": "牛奶", "category": "protein", "edibleRatio": 1.0, "caloriesPer100g": 54, "proteinPer100g": 3.0, "source": "中国食物成分表（第6版）" },
  { "name": "鸡胸肉", "category": "protein", "edibleRatio": 1.0, "caloriesPer100g": 133, "proteinPer100g": 19.4, "source": "中国食物成分表（第6版）" },
  { "name": "大米", "category": "staple", "edibleRatio": 1.0, "caloriesPer100g": 346, "proteinPer100g": 7.4, "source": "中国食物成分表（第6版）" },
  { "name": "土豆", "category": "staple", "edibleRatio": 0.94, "caloriesPer100g": 81, "proteinPer100g": 2.6, "source": "中国食物成分表（第6版）" }
]
'@

Write-File "src/data/carbonFactors.json" @'
[
  { "name": "西红柿", "productionFactor": 1.3, "wasteFactor": 0.2, "unit": "kg", "source": "公开排放系数数据集" },
  { "name": "鸡蛋", "productionFactor": 4.0, "wasteFactor": 0.3, "unit": "kg", "source": "公开排放系数数据集" },
  { "name": "牛奶", "productionFactor": 1.5, "wasteFactor": 0.4, "unit": "kg", "source": "公开排放系数数据集" },
  { "name": "鸡胸肉", "productionFactor": 6.5, "wasteFactor": 0.5, "unit": "kg", "source": "公开排放系数数据集" },
  { "name": "大米", "productionFactor": 3.2, "wasteFactor": 0.3, "unit": "kg", "source": "公开排放系数数据集" },
  { "name": "土豆", "productionFactor": 0.9, "wasteFactor": 0.2, "unit": "kg", "source": "公开排放系数数据集" }
]
'@

Write-File "src/data/tagPool.json" @'
[
  { "id": "tag_spicy_0", "label": "不辣", "category": "spice", "enabled": true },
  { "id": "tag_spicy_1", "label": "微辣", "category": "spice", "enabled": true },
  { "id": "tag_cuisine_home", "label": "家常", "category": "cuisine", "enabled": true },
  { "id": "tag_method_fry", "label": "炒", "category": "method", "enabled": true },
  { "id": "tag_method_boil", "label": "煮", "category": "method", "enabled": true },
  { "id": "tag_method_steam", "label": "蒸", "category": "method", "enabled": true }
]
'@

Write-File "src/data/foodSafetyTips.json" @'
[
  { "name": "豆角", "tips": ["此食材不宜生食，需充分加热煮熟"] },
  { "name": "四季豆", "tips": ["此食材不宜生食，需充分加热煮熟"] },
  { "name": "生肉", "tips": ["此食材不宜生食，需彻底加热"] }
]
'@

Write-File "src/data/recipeWhitelist.js" @'
// 真实菜谱白名单：均为各菜谱网站有大量做法记录的经典家常菜
// 作用：约束 AI 只能从这些菜中挑选，避免凭空生成"可能不好吃"的菜
// 扩充原则：只用真实存在的常见菜，菜名尽量 ≤6 字，覆盖荤菜 / 素菜 / 蛋豆制品 / 汤羹 / 凉菜 / 主食 / 烤箱 / 早餐
export const RECIPE_WHITELIST = [
  // ── 基础家常（原有）──
  "番茄炒蛋", "青椒肉丝", "鱼香肉丝", "宫保鸡丁", "麻婆豆腐",
  "红烧肉", "糖醋排骨", "可乐鸡翅", "土豆炖牛肉", "醋溜土豆丝",
  "干煸豆角", "蒜蓉西兰花", "上汤娃娃菜", "白灼生菜", "凉拌黄瓜",
  "拍黄瓜", "凉拌木耳", "皮蛋豆腐", "西红柿鸡蛋汤", "紫菜蛋花汤",
  "冬瓜排骨汤", "玉米排骨汤", "番茄牛腩汤", "鸡蛋羹", "清蒸鲈鱼",
  "粉蒸肉", "蒜蓉粉丝蒸虾", "香菇滑鸡", "蛋炒饭", "扬州炒饭",
  "番茄鸡蛋面", "葱油拌面", "韭菜鸡蛋饺子", "猪肉白菜饺子", "煎饺",
  "香煎豆腐", "红烧茄子", "地三鲜", "干锅花菜", "手撕包菜",
  "酸辣土豆丝", "蚝油生菜", "蒜蓉油麦菜", "清炒菠菜", "番茄豆腐",
  "家常豆腐", "蚂蚁上树", "回锅肉", "木须肉", "京酱肉丝",
  "酸菜鱼", "水煮肉片", "水煮鱼", "烤鸡翅", "烤茄子",
  "孜然羊肉", "土豆烧鸡", "小鸡炖蘑菇", "白菜炖豆腐", "鸡蛋饼",
  "蔬菜沙拉", "水果沙拉", "燕麦粥", "南瓜粥", "皮蛋瘦肉粥",
  "红烧鸡腿", "可乐鸡腿", "香辣鸡丁", "蒜蓉粉丝娃娃菜", "青椒炒蛋",
  "胡萝卜炒肉", "西芹百合", "香菇青菜", "韭菜炒鸡蛋", "肉末茄子",

  // ── 荤菜：猪肉 / 牛羊 / 禽类 ──
  "红烧排骨", "红烧猪蹄", "糖醋里脊", "糖醋鱼", "红烧鱼",
  "红烧带鱼", "干煎带鱼", "清蒸鱼", "剁椒鱼头", "红烧鲫鱼",
  "香煎小黄鱼", "油焖大虾", "白灼虾", "香辣虾", "椒盐虾",
  "蒜蓉扇贝", "粉丝扇贝", "辣炒蛤蜊", "爆炒鱿鱼", "青椒炒肉",
  "蒜苔炒肉", "豆角炒肉", "洋葱炒肉", "莴笋炒肉", "杏鲍菇炒肉",
  "荷兰豆炒肉", "芹菜炒香干", "肉末豆腐", "肉末粉丝", "肉末豇豆",
  "咕咾肉", "菠萝咕咾肉", "梅菜扣肉", "粉蒸排骨", "红烧狮子头",
  "四喜丸子", "珍珠丸子", "香辣鸡翅", "宫保虾球", "咖喱鸡",
  "咖喱牛肉", "咖喱土豆", "大盘鸡", "三杯鸡", "白切鸡",
  "口水鸡", "盐焗鸡", "手撕鸡", "黄焖鸡", "卤鸡腿",
  "卤牛肉", "酱牛肉", "黑椒牛柳", "蚝油牛肉", "孜然牛肉",
  "蒜香排骨", "排骨炖豆角", "水煮牛肉", "小炒肉", "啤酒鸭",
  "老鸭汤", "香煎鸡胸", "黑椒牛排", "香煎三文鱼", "烤三文鱼",

  // ── 素菜 / 菌菇 / 豆制品 ──
  "醋溜白菜", "酸辣白菜", "干锅包菜", "蒜蓉空心菜", "清炒菜心",
  "清炒苋菜", "蒜蓉茼蒿", "清炒西葫芦", "西葫芦炒蛋", "黄瓜炒蛋",
  "丝瓜炒蛋", "苦瓜炒蛋", "洋葱炒蛋", "木耳炒蛋", "番茄炒菜花",
  "花菜炒肉", "清炒芦笋", "蚝油香菇", "油焖笋", "春笋炒肉",
  "蒜蓉菠菜", "清炒豆苗", "素炒三丝", "糖醋藕丁", "干锅茶树菇",
  "韭菜炒豆干", "腐竹炒肉", "油豆腐烧肉", "香菇油菜", "蒜蓉秋葵",
  "蚝油杏鲍菇", "清炒山药", "上汤菠菜", "豆豉蒸排骨", "虎皮青椒",

  // ── 凉菜 ──
  "凉拌粉丝", "凉拌海带丝", "凉拌三丝", "凉拌豆芽", "凉拌腐竹",
  "凉拌金针菇", "凉拌鸡丝", "老醋花生", "蒜泥白肉", "夫妻肺片",
  "小葱拌豆腐", "香椿拌豆腐", "糖拌西红柿", "凉拌莴笋", "凉拌菠菜",

  // ── 汤羹 ──
  "酸辣汤", "丝瓜蛋汤", "冬瓜丸子汤", "萝卜排骨汤", "海带排骨汤",
  "莲藕排骨汤", "山药排骨汤", "菌菇汤", "奶油蘑菇汤", "南瓜浓汤",
  "玉米浓汤", "罗宋汤", "味噌汤", "羊肉汤", "番茄豆腐汤",
  "白菜豆腐汤", "冬瓜虾皮汤", "紫菜虾皮汤", "银耳莲子羹", "红枣银耳汤",

  // ── 主食 / 面点 ──
  "酱油炒饭", "咖喱炒饭", "腊肠焖饭", "煲仔饭", "卤肉饭",
  "牛肉盖饭", "照烧鸡腿饭", "咖喱饭", "蛋包饭", "芝士焗饭",
  "番茄意面", "奶油培根意面", "土豆泥", "炒河粉", "炒米粉",
  "酸辣粉", "牛肉面", "红烧牛肉面", "炸酱面", "热干面",
  "担担面", "油泼面", "阳春面", "馄饨", "抄手",
  "烧麦", "葱油饼", "鸡蛋灌饼", "手抓饼", "土豆饼",
  "南瓜饼", "韭菜盒子", "锅贴", "生煎", "肉夹馍",
  "三明治", "饭团", "拌饭", "石锅拌饭", "豆角焖面",

  // ── 烤箱 / 快手 / 早餐 ──
  "烤红薯", "烤南瓜", "烤蔬菜", "烤鸡腿", "烤排骨",
  "烤鱼", "锡纸金针菇", "烤玉米", "烤土豆", "烤蘑菇",
  "小米粥", "八宝粥", "蒸红薯", "蒸玉米", "凯撒沙拉"
];

export function whitelistNames() {
  return RECIPE_WHITELIST;
}
'@

Write-File "src/data/foodPrices.js" @'
// 食材价格参考表：取多个买菜渠道的公开参考价，供采购预估使用
// 说明：叮咚买菜 / 盒马鲜生 / 美团买菜 均有反爬，无法稳定实时抓取，
//      这里维护一份「多平台参考价」，数值为常见一线城市日常价，按斤（或个）计价。
export const PRICE_SOURCES = ["叮咚买菜", "盒马鲜生", "美团买菜", "菜市场"];

const T = (name, unit, prices, aliases = []) => ({ name, unit, prices, aliases });

export const FOOD_PRICES = [
  // ── 蔬菜 ──
  T("西红柿", "斤", [4.5, 5.2, 4.2, 3.5], ["番茄"]),
  T("黄瓜", "斤", [3.8, 4.5, 3.5, 3.0]),
  T("土豆", "斤", [2.5, 3.2, 2.3, 2.0], ["马铃薯", "洋芋"]),
  T("茄子", "斤", [4.2, 5.0, 3.9, 3.2]),
  T("青椒", "斤", [4.8, 5.5, 4.5, 3.8], ["柿子椒"]),
  T("尖椒", "斤", [5.0, 5.8, 4.6, 4.0], ["辣椒"]),
  T("菠菜", "斤", [5.5, 6.2, 5.2, 4.2]),
  T("生菜", "斤", [4.0, 4.8, 3.8, 3.0]),
  T("油麦菜", "斤", [4.2, 5.0, 4.0, 3.2]),
  T("小白菜", "斤", [3.5, 4.2, 3.2, 2.5], ["青菜", "小油菜"]),
  T("大白菜", "斤", [2.0, 2.6, 1.8, 1.5], ["白菜"]),
  T("娃娃菜", "斤", [4.5, 5.2, 4.2, 3.5]),
  T("包菜", "斤", [2.2, 2.8, 2.0, 1.6], ["圆白菜", "卷心菜"]),
  T("西兰花", "斤", [5.5, 6.5, 5.2, 4.2]),
  T("花菜", "斤", [4.5, 5.2, 4.2, 3.5], ["菜花", "花椰菜"]),
  T("芹菜", "斤", [3.8, 4.5, 3.5, 2.8]),
  T("西芹", "斤", [4.5, 5.2, 4.2, 3.5]),
  T("韭菜", "斤", [4.0, 4.8, 3.8, 3.0]),
  T("蒜苔", "斤", [6.5, 7.5, 6.2, 5.5], ["蒜薹"]),
  T("豆角", "斤", [6.0, 7.0, 5.8, 5.0], ["豇豆"]),
  T("荷兰豆", "斤", [8.5, 9.5, 8.2, 7.0]),
  T("藕", "斤", [5.5, 6.5, 5.2, 4.5], ["莲藕"]),
  T("山药", "斤", [6.5, 7.5, 6.2, 5.2]),
  T("南瓜", "斤", [2.8, 3.5, 2.6, 2.2]),
  T("冬瓜", "斤", [2.0, 2.6, 1.8, 1.5]),
  T("丝瓜", "斤", [4.5, 5.2, 4.2, 3.5]),
  T("苦瓜", "斤", [5.0, 5.8, 4.8, 4.0]),
  T("西葫芦", "斤", [3.0, 3.6, 2.8, 2.2]),
  T("白萝卜", "斤", [2.2, 2.8, 2.0, 1.6], ["萝卜"]),
  T("胡萝卜", "斤", [2.5, 3.2, 2.3, 1.9]),
  T("玉米", "斤", [3.5, 4.2, 3.2, 2.6]),
  T("洋葱", "斤", [2.8, 3.5, 2.5, 2.0]),
  T("大葱", "斤", [3.5, 4.2, 3.2, 2.6], ["葱"]),
  T("姜", "斤", [6.0, 7.0, 5.8, 5.0], ["生姜"]),
  T("蒜", "斤", [6.5, 7.5, 6.2, 5.5], ["大蒜"]),
  T("芦笋", "斤", [9.0, 10.0, 8.5, 7.5]),
  T("秋葵", "斤", [7.0, 8.0, 6.5, 5.5]),

  // ── 菌菇 / 豆制品 ──
  T("蘑菇", "斤", [5.0, 6.0, 4.8, 4.0], ["平菇"]),
  T("香菇", "斤", [7.0, 8.0, 6.5, 5.5]),
  T("金针菇", "斤", [4.5, 5.5, 4.2, 3.5]),
  T("杏鲍菇", "斤", [5.5, 6.5, 5.2, 4.5]),
  T("口蘑", "斤", [8.0, 9.0, 7.5, 6.5]),
  T("木耳", "斤", [30.0, 35.0, 28.0, 25.0]),
  T("腐竹", "斤", [12.0, 14.0, 11.0, 9.0]),
  T("豆腐", "斤", [3.0, 3.5, 2.8, 2.2]),
  T("豆干", "斤", [8.0, 9.0, 7.5, 6.5], ["香干"]),
  T("豆皮", "斤", [7.0, 8.0, 6.5, 5.5]),

  // ── 蛋 / 肉 / 水产 ──
  T("鸡蛋", "个", [1.2, 1.5, 1.1, 0.9]),
  T("鸭蛋", "个", [1.8, 2.2, 1.7, 1.5]),
  T("猪肉", "斤", [15.0, 17.0, 14.0, 12.0]),
  T("五花肉", "斤", [18.0, 20.0, 17.0, 15.0]),
  T("猪里脊", "斤", [20.0, 22.0, 19.0, 16.0], ["里脊"]),
  T("排骨", "斤", [28.0, 30.0, 26.0, 24.0]),
  T("牛肉", "斤", [42.0, 45.0, 40.0, 38.0]),
  T("牛腩", "斤", [45.0, 48.0, 42.0, 40.0]),
  T("羊肉", "斤", [45.0, 48.0, 42.0, 40.0]),
  T("鸡胸肉", "斤", [12.0, 14.0, 11.0, 10.0], ["鸡胸"]),
  T("鸡腿", "斤", [13.0, 15.0, 12.0, 10.0]),
  T("鸡翅", "斤", [22.0, 25.0, 20.0, 18.0]),
  T("鸭肉", "斤", [18.0, 20.0, 17.0, 15.0]),
  T("腊肠", "斤", [35.0, 38.0, 32.0, 28.0], ["香肠"]),
  T("火腿", "斤", [25.0, 28.0, 22.0, 20.0]),
  T("培根", "斤", [30.0, 33.0, 28.0, 25.0]),
  T("虾", "斤", [35.0, 38.0, 32.0, 30.0], ["基围虾", "虾仁"]),
  T("鲈鱼", "斤", [22.0, 25.0, 20.0, 18.0]),
  T("带鱼", "斤", [20.0, 22.0, 18.0, 16.0]),
  T("鲫鱼", "斤", [15.0, 17.0, 13.0, 12.0]),
  T("鱿鱼", "斤", [20.0, 22.0, 18.0, 16.0]),
  T("蛤蜊", "斤", [12.0, 14.0, 10.0, 9.0], ["花蛤"]),
  T("扇贝", "斤", [25.0, 28.0, 22.0, 20.0]),

  // ── 主食 / 干货 / 奶 ──
  T("大米", "斤", [3.5, 4.2, 3.2, 2.8], ["米"]),
  T("面粉", "斤", [2.5, 3.0, 2.3, 2.0]),
  T("面条", "斤", [4.0, 4.5, 3.8, 3.2], ["鲜面条"]),
  T("挂面", "斤", [5.0, 5.5, 4.8, 4.2]),
  T("饺子皮", "斤", [5.0, 5.5, 4.8, 4.0]),
  T("馄饨皮", "斤", [5.0, 5.5, 4.8, 4.0]),
  T("馒头", "斤", [4.0, 4.5, 3.8, 3.0]),
  T("小米", "斤", [6.0, 7.0, 5.5, 5.0]),
  T("燕麦", "斤", [8.0, 9.0, 7.5, 6.5]),
  T("紫菜", "斤", [40.0, 45.0, 35.0, 30.0]),
  T("海带", "斤", [8.0, 9.0, 7.0, 6.0]),
  T("粉丝", "斤", [8.0, 9.0, 7.0, 6.5]),
  T("粉条", "斤", [9.0, 10.0, 8.0, 7.0]),
  T("淀粉", "斤", [4.0, 4.5, 3.8, 3.2]),
  T("牛奶", "升", [12.0, 13.0, 11.0, 10.0]),
  T("酸奶", "斤", [10.0, 11.0, 9.0, 8.0]),
  T("红枣", "斤", [20.0, 22.0, 18.0, 16.0]),
  T("枸杞", "斤", [40.0, 45.0, 35.0, 30.0])
];

function findEntry(name) {
  const n = String(name || "").trim();
  if (!n) return null;
  const exact = FOOD_PRICES.find((e) => e.name === n || e.aliases.includes(n));
  if (exact) return exact;
  // 包含匹配取最长的条目名，避免「猪肉」被「猪里脊」的短别名误命中
  const cands = FOOD_PRICES.filter(
    (e) => n.includes(e.name) || e.name.includes(n) || e.aliases.some((a) => n.includes(a))
  );
  if (!cands.length) return null;
  return cands.sort((a, b) => b.name.length - a.name.length)[0];
}

function round1(n) {
  return Math.round(n * 10) / 10;
}

// 返回该食材在多平台的价格信息；未收录时给一个保守均价兜底
export function priceInfo(name) {
  const entry = findEntry(name);
  if (!entry) {
    return { avg: 6, min: 6, max: 6, unit: "份", cheapest: "", matched: false, sources: [] };
  }
  const sources = PRICE_SOURCES.map((source, i) => ({ source, price: entry.prices[i] }));
  const sorted = [...sources].sort((a, b) => a.price - b.price);
  const avg = sources.reduce((s, x) => s + x.price, 0) / sources.length;
  return {
    avg: round1(avg),
    min: sorted[0].price,
    max: sorted[sorted.length - 1].price,
    unit: entry.unit,
    cheapest: sorted[0].source,
    matched: true,
    sources
  };
}
'@


Write-File "src/data/presetRecipes.js" @'
export const presetRecipes = [
  { id: "preset_1", name: "番茄炒蛋", scene: "onePerson", reason: "高蛋白低脂，10 分钟出锅", cookTime: 10, difficulty: "easy", calories: 320, protein: 22, tags: ["家常", "快手"], ingredients: [{ name: "西红柿", amount: 2, unit: "个" }, { name: "鸡蛋", amount: 2, unit: "个" }], steps: ["西红柿切块", "蛋液打散", "热油炒蛋盛出", "下番茄炒出汁", "回锅翻炒调味"], source: "preset" },
  { id: "preset_2", name: "水煮鸡胸", scene: "fatLoss", reason: "低脂高蛋白，减脂首选", cookTime: 15, difficulty: "easy", calories: 220, protein: 38, tags: ["减脂", "煮"], ingredients: [{ name: "鸡胸肉", amount: 200, unit: "g" }], steps: ["鸡胸肉冷水下锅", "加姜片料酒", "煮 12 分钟", "捞出切片"], source: "preset" }
];
'@

# ───────────────────────────── 组件 ─────────────────────────────
Write-File "src/components/BarChart.js" @'
export function renderBarChart(el, { data = [], max }) {
  const m = max || Math.max(1, ...data.map((d) => d.value || 0));
  el.innerHTML = `<div class="bar-chart">${data
    .map(
      (d) =>
        `<div class="bar-col"><div class="bar-wrap"><div class="bar" style="height:${Math.max(2, ((d.value || 0) / m) * 100)}%"><span>${d.value || 0}</span></div></div>${d.label ? `<div class="bar-label" title="${d.label}">${d.label}</div>` : ""}</div>`
    )
    .join("")}</div>`;
}
'@

Write-File "src/components/StackedBar.js" @'
export function renderStackedBar(el, { used = 0, wasted = 0 }) {
  const total = used + wasted || 1;
  el.innerHTML = `<div class="stacked"><div class="used" style="width:${(used / total) * 100}%"></div><div class="wasted" style="width:${(wasted / total) * 100}%"></div></div>`;
}
'@

Write-File "src/components/TagFilter.js" @'
export function renderTagFilter(el, { tags = [], selected = [], onChange }) {
  el.innerHTML = tags
    .filter((t) => t.enabled)
    .map((t) => `<span class="tag" data-id="${t.id}" style="${selected.includes(t.id) ? "background:var(--brand);color:#fff" : ""}">${t.label}</span>`)
    .join("");
  el.querySelectorAll(".tag").forEach((s) =>
    s.addEventListener("click", () => onChange?.(s.dataset.id))
  );
}
'@

Write-File "src/components/Modal.js" @'
// 通用弹窗：支持标题 / 内容 HTML / 确认·取消回调
// onConfirm 返回 false 可阻止关闭（用于表单校验失败）
// 返回 { close, el }，调用方可手动关闭（如异步操作完成后）
export function openModal({ title, content, confirmText, cancelText = "取消", onConfirm, onCancel }) {
  const mask = document.createElement("div");
  mask.className = "modal-mask";
  const hasConfirm = !!confirmText;

  mask.innerHTML = `
    <div class="modal-card" role="dialog" aria-modal="true">
      <h3>${title ?? ""}</h3>
      <div class="modal-body">${content ?? ""}</div>
      <div class="modal-footer">
        ${hasConfirm
          ? `<button type="button" class="btn modal-cancel">${cancelText}</button><button type="button" class="btn modal-confirm">${confirmText}</button>`
          : `<button type="button" class="btn modal-confirm">关闭</button>`}
      </div>
    </div>`;

  const close = () => mask.remove();

  mask.querySelector(".modal-confirm").onclick = () => {
    if (hasConfirm && typeof onConfirm === "function") {
      const keep = onConfirm(mask);
      if (keep === false) return;
    }
    close();
  };
  const cancelBtn = mask.querySelector(".modal-cancel");
  if (cancelBtn) {
    cancelBtn.onclick = () => {
      if (typeof onCancel === "function") onCancel(mask);
      close();
    };
  }
  mask.onclick = (e) => {
    if (e.target === mask) {
      if (hasConfirm && typeof onCancel === "function") onCancel(mask);
      close();
    }
  };

  document.body.appendChild(mask);
  return { close, el: mask };
}
'@

Write-File "src/components/Skeleton.js" @'
// 加载占位：结构与真实卡片接近，避免加载完成时布局跳动
// hint 使用产品自己的语气，不写通用填充文案
export function skeletonCards(count = 2, hint = "") {
  const card = `
    <div class="card sk-card-wrap">
      <div class="sk sk-line sk-title w45"></div>
      <div class="sk sk-line w75"></div>
      <div class="sk sk-line"></div>
      <div class="sk sk-line w60"></div>
    </div>`;
  const head = hint
    ? `<p class="loading-hint">${hint}<span class="loading-dots"><i></i><i></i><i></i></span></p>`
    : "";
  return head + card.repeat(Math.max(1, count));
}

// 列表型占位（库存识别结果等）
export function skeletonLines(count = 3, hint = "") {
  const line = `
    <div class="sk-card-wrap" style="display:flex;gap:10px;align-items:center;padding:8px 0">
      <div class="sk" style="width:34px;height:34px;border-radius:10px"></div>
      <div style="flex:1"><div class="sk sk-line w60" style="margin:2px 0 6px"></div><div class="sk sk-line w30" style="margin:0"></div></div>
    </div>`;
  const head = hint
    ? `<p class="loading-hint">${hint}<span class="loading-dots"><i></i><i></i><i></i></span></p>`
    : "";
  return head + line.repeat(Math.max(1, count));
}
'@

Write-File "src/components/EmptyState.js" @'
export function renderEmpty(el, { text = "暂无数据", sub = "", icon = "📭" } = {}) {
  el.innerHTML = `<div class="empty"><span class="ic">${icon}</span><div class="t">${text}</div>${sub ? `<div class="s">${sub}</div>` : ""}</div>`;
}
'@

# ───────────────────────────── 业务模块 ─────────────────────────────
Write-File "src/modules/auth/index.js" @'
// 登录 / 注册页
import { authService } from "../../services/authService.js";
import {
  setActiveUser,
  hydrate,
  hasGuestData,
  hasRemoteData,
  clearGuestData
} from "../../store/persistence.js";

// 登录成功后的数据接管：优先云端，其次本机缓存；本机有游客数据时询问是否导入
async function enterAccount(user, store) {
  setActiveUser(user.id);
  let remote = {};
  try {
    remote = await authService.fetchState();
  } catch (e) {
    console.warn("云端数据读取失败，先使用本机缓存", e.message);
  }
  let data = hasRemoteData(remote) ? remote : hydrate(user.id);
  if (!hasRemoteData(remote) && hasGuestData()) {
    if (window.confirm(`检测到本机存有游客模式的数据，是否导入到账号「${user.username}」？`)) {
      data = hydrate(null);
      clearGuestData();
    }
  }
  store.dispatch({ type: "USER_LOGIN", payload: { user, state: data } });
  location.hash = "#/";
}

export function renderAuth(container, state, store) {
  let mode = "login";

  container.innerHTML = `
    <section class="auth">
      <div class="auth-hero">
        <span class="auth-logo" aria-hidden="true">🌿</span>
        <h2>欢迎来到食光智厨</h2>
        <p class="muted">登录后，库存 · 日记 · 账本按账号独立保存，换设备也能找回</p>
      </div>
      <div class="card auth-card">
        <div class="auth-tabs" role="tablist" aria-label="登录或注册">
          <button type="button" class="auth-tab active" data-mode="login" role="tab" aria-selected="true">登录</button>
          <button type="button" class="auth-tab" data-mode="register" role="tab" aria-selected="false">注册</button>
        </div>
        <form id="auth-form" novalidate>
          <label class="auth-field">
            <span>用户名</span>
            <input id="auth-username" type="text" autocomplete="username" placeholder="2-20 位，支持中文" />
          </label>
          <label class="auth-field">
            <span>密码</span>
            <input id="auth-password" type="password" autocomplete="current-password" placeholder="至少 6 位" />
          </label>
          <label class="auth-field" id="auth-confirm-field" hidden>
            <span>确认密码</span>
            <input id="auth-password2" type="password" autocomplete="new-password" placeholder="再输入一次密码" />
          </label>
          <p class="auth-err" id="auth-err" role="alert"></p>
          <button type="submit" class="btn-block" id="auth-submit">登录</button>
        </form>
        <div class="auth-foot">
          <button type="button" class="auth-guest" id="auth-guest">先以游客模式试用</button>
          <p class="muted">游客数据只存在这台设备；登录后可在「我的」里导入到账号。</p>
        </div>
      </div>
    </section>`;

  const form = container.querySelector("#auth-form");
  const errEl = container.querySelector("#auth-err");
  const submitBtn = container.querySelector("#auth-submit");
  const confirmField = container.querySelector("#auth-confirm-field");
  const nameInput = container.querySelector("#auth-username");
  const passInput = container.querySelector("#auth-password");
  const pass2Input = container.querySelector("#auth-password2");

  const showError = (msg) => {
    errEl.textContent = msg;
    errEl.classList.add("show");
  };

  const setBusy = (busy) => {
    submitBtn.disabled = busy;
    submitBtn.textContent = busy ? "处理中…" : mode === "login" ? "登录" : "注册并登录";
  };

  const setMode = (next) => {
    mode = next;
    container.querySelectorAll(".auth-tab").forEach((b) => {
      const on = b.dataset.mode === mode;
      b.classList.toggle("active", on);
      b.setAttribute("aria-selected", on ? "true" : "false");
    });
    confirmField.hidden = mode !== "register";
    passInput.autocomplete = mode === "login" ? "current-password" : "new-password";
    errEl.textContent = "";
    errEl.classList.remove("show");
    setBusy(false);
  };

  container.querySelectorAll(".auth-tab").forEach((b) => {
    b.onclick = () => setMode(b.dataset.mode);
  });

  container.querySelector("#auth-guest").onclick = () => {
    authService.setGuest(true);
    location.hash = "#/";
  };

  form.onsubmit = async (e) => {
    e.preventDefault();
    const username = nameInput.value.trim();
    const password = passInput.value;
    if (!username || !password) {
      showError("请填写用户名和密码");
      return;
    }
    if (mode === "register") {
      if (password.length < 6) {
        showError("密码至少 6 位");
        return;
      }
      if (password !== pass2Input.value) {
        showError("两次输入的密码不一致");
        return;
      }
    }
    setBusy(true);
    errEl.classList.remove("show");
    try {
      const user =
        mode === "register"
          ? await authService.register(username, password)
          : await authService.login(username, password);
      await enterAccount(user, store);
    } catch (err) {
      showError(err.message || "操作失败，请稍后重试");
      setBusy(false);
    }
  };
}
'@

Write-File "src/modules/recommend/index.js" @'
import { recommend, recommendFromIngredients } from "../../services/glmService.js";
import { RECIPE_WHITELIST } from "../../data/recipeWhitelist.js";
import { compressImage } from "../../utils/image.js";
import { formatDate, inferMealType } from "../../utils/date.js";
import { skeletonCards } from "../../components/Skeleton.js";

const MAX_FILE_BYTES = 10 * 1024 * 1024; // 10MB

const SCENES = [
  { value: "fatLoss", label: "减脂", icon: "🥗" },
  { value: "examWeek", label: "考试周", icon: "📚" },
  { value: "dorm", label: "宿舍党", icon: "🛏️" },
  { value: "onePerson", label: "一人食", icon: "🍱" }
];

const BUDGETS = [
  { value: 0, label: "不限" },
  { value: 10, label: "≤10 元" },
  { value: 20, label: "≤20 元" },
  { value: 30, label: "≤30 元" },
  { value: 50, label: "≤50 元" }
];

// 模块级缓存：跨路由切换保留上次上传的压缩图，保证「换一批」可用
let cachedImage = "";
// 当前图片是否为「新换的、尚未识别」：为 true 时下次请求必须重新识别图片，不能走换一批
let imageDirty = false;

// 换一批时的差异化侧重（每批轮换，不会连续两批用同一侧重）
const FOCUS_POOL = ["快手小炒", "清淡蒸煮", "凉拌小菜", "汤羹", "一锅出", "烤箱菜", "主食搭配"];
let lastFocus = "";

// 后端累积的真实菜谱标题（豆果美食），后端不可用时退化为仅白名单
let recipeLibrary = [];
let libraryLoaded = false;

async function ensureLibrary() {
  if (libraryLoaded) return;
  libraryLoaded = true;
  try {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 3000);
    const res = await fetch("/api/recipes/library", { signal: ctrl.signal });
    clearTimeout(timer);
    if (res.ok) {
      const data = await res.json();
      recipeLibrary = (data.items || []).map((i) => i.title).filter(Boolean);
    }
  } catch {
    // 忽略：仅使用内置白名单
  }
}

function normName(n) {
  return String(n || "").replace(/[\s·、｜|,，。．.()（）【】\[\]「」]/g, "").toLowerCase();
}

// 甜品 / 烘焙类不算正餐，排到候选池末尾，避免随机打乱后挤占提示词名额
const DESSERT_WORD = /(蛋糕|饼干|面包|吐司|司康|蛋挞|曲奇|布丁|慕斯|泡芙|披萨|马芬|千层|绿豆糕|粽子|奶茶|拿铁|奶昔|甜点|甜品|炸牛奶|松饼|雪糕|冰淇淋|糖水)/;

function shuffle(arr) {
  const a = [...arr];
  for (let i = a.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [a[i], a[j]] = [a[j], a[i]];
  }
  return a;
}

// 候选菜池：白名单 + 真实菜谱库；与冰箱食材相关的排前面
// 先随机打乱再截断：提示词只取前一批候选，打乱后每批看到的子集不同，避免总是那几道热门菜
function buildCandidates(detected = []) {
  const pool = [...new Set([...RECIPE_WHITELIST, ...recipeLibrary].filter(Boolean))];
  const all = [
    ...shuffle(pool.filter((n) => !DESSERT_WORD.test(n))),
    ...shuffle(pool.filter((n) => DESSERT_WORD.test(n)))
  ];
  const related = detected.length
    ? all.filter((n) => detected.some((d) => n.includes(d) || d.includes(n)))
    : [];
  return [...new Set([...related, ...all])].slice(0, 240);
}

export function renderRecommend(container, state, store) {
  container.innerHTML = `
    <div class="card">
      <h3><span class="ic">🍲</span>场景化荐菜</h3>
      <p class="muted">上传清晰的冰箱 / 食材照片 + 选择场景，AI 返回 3 个菜谱</p>
      <label class="upload-zone" for="rec-file" id="rec-zone">
        <span class="ic">📸</span>
        <div class="title">点击上传冰箱 / 食材照片</div>
        <div class="hint">支持 JPG / PNG，≤10MB</div>
        <input type="file" accept="image/*" id="rec-file" class="hidden-file" />
      </label>
      <span id="rec-size" class="muted" style="display:block;margin-top:8px"></span>
      <div style="margin:14px 0 8px;font-size:13px;color:var(--text-soft);font-weight:600">选择用餐场景</div>
      <div class="chips" id="rec-scene">
        ${SCENES.map((s) => `<span class="chip${s.value === "onePerson" ? " active" : ""}" data-scene="${s.value}">${s.icon} ${s.label}</span>`).join("")}
      </div>
      <div style="margin:14px 0 8px;font-size:13px;color:var(--text-soft);font-weight:600">每餐预算</div>
      <div class="chips" id="rec-budget">
        ${BUDGETS.map((b) => `<span class="chip${b.value === 20 ? " active" : ""}" data-budget="${b.value}">${b.label}</span>`).join("")}
      </div>
      <button id="rec-go" class="btn-block" style="margin-top:16px" disabled>开始推荐</button>
      <div id="rec-out" style="margin-top:14px"></div>
    </div>`;

  let compressedImg = cachedImage;
  let currentScene = "onePerson";
  let currentBudget = 20;
  let batchCount = 0; // 换一批计数：>0 时提示 AI 返回与之前不同的菜谱
  const fileInput = container.querySelector("#rec-file");
  const zone = container.querySelector("#rec-zone");
  const sizeTip = container.querySelector("#rec-size");
  const goBtn = container.querySelector("#rec-go");
  const out = container.querySelector("#rec-out");

  // 重置上传框：移除图片、恢复占位文字
  function resetZone() {
    zone.classList.remove("has-image");
    const old = zone.querySelector(".preview-img");
    if (old) old.remove();
  }

  // 从其他栏目切回时，恢复上次上传的图片（缓存于模块级，换一批仍可用）
  if (compressedImg) {
    zone.classList.add("has-image");
    const img = document.createElement("img");
    img.className = "preview-img";
    img.src = compressedImg;
    img.alt = "上传预览";
    zone.appendChild(img);
    goBtn.disabled = false;
    sizeTip.textContent = "已保留上次上传的照片（点击图片可更换）";
  }

  // 场景 chip 切换（限定在场景容器内，避免与预算 chip 冲突）
  container.querySelectorAll("#rec-scene .chip").forEach((chip) => {
    chip.onclick = () => {
      container.querySelectorAll("#rec-scene .chip").forEach((c) => c.classList.remove("active"));
      chip.classList.add("active");
      currentScene = chip.dataset.scene;
    };
  });

  // 预算档位 chip 切换
  container.querySelectorAll("#rec-budget .chip").forEach((chip) => {
    chip.onclick = () => {
      container.querySelectorAll("#rec-budget .chip").forEach((c) => c.classList.remove("active"));
      chip.classList.add("active");
      currentBudget = Number(chip.dataset.budget) || 0;
    };
  });

  fileInput.onchange = async () => {
    const file = fileInput.files[0];
    compressedImg = "";
    cachedImage = "";
    resetZone();
    sizeTip.textContent = "";
    goBtn.disabled = true;
    out.innerHTML = "";
    batchCount = 0; // 换了新图片，批次重新计数
    if (!file) return;

    if (file.size > MAX_FILE_BYTES) {
      out.innerHTML = `<p style="color:var(--danger)">图片过大（${(file.size / 1024 / 1024).toFixed(1)}MB），请选择 ≤10MB 的图片。</p>`;
      return;
    }
    try {
      compressedImg = await compressImage(file, { maxSize: 1024, quality: 0.8 });
      cachedImage = compressedImg;
      const bytes = Math.round((compressedImg.length * 3) / 4);
      // 图片留在绿框内，隐藏原有占位文字（input 仍在 label 内，点击图片可更换）
      zone.classList.add("has-image");
      const img = document.createElement("img");
      img.className = "preview-img";
      img.src = compressedImg;
      img.alt = "上传预览";
      zone.appendChild(img);
      sizeTip.textContent = `原图 ${(file.size / 1024).toFixed(0)} KB → 压缩后 ${(bytes / 1024).toFixed(0)} KB（点击图片可更换）`;
      goBtn.disabled = false;
      // 换了新图片 = 重新开始一轮推荐：清空上一轮的识别结果，避免被误判为「换一批」
      imageDirty = true;
      store.dispatch({ type: "RECIPE_CLEAR_RESULT" });
    } catch (e) {
      resetZone();
      out.innerHTML = `<p style="color:var(--danger)">图片读取失败，请换一张清晰的图片重试。</p>`;
    }
  };

  // 渲染推荐卡片（纯展示，不写 store；首次结果与页面重进后的恢复共用）
  function paintResult({ recipes, detectedIngredients = [] }, { allowRefresh = true } = {}) {
    const detectedHtml = detectedIngredients.length
      ? `<p class="muted">🤖 AI 识别到食材：<b style="color:var(--brand-dark)">${detectedIngredients.join("、")}</b></p>`
      : `<p class="muted" style="color:var(--warn)">⚠️ AI 未能从图中识别到明确食材，菜谱可能不准确，建议重传更清晰的照片。</p>`;

    // 判定食材是否已有：优先用 AI 返回的 owned 字段，否则与识别出的食材做名称比对
    const detectedNames = (detectedIngredients || []).map((s) => String(s));
    const isOwned = (name) => detectedNames.some((d) => d.includes(name) || name.includes(d));

    const cardsHtml = recipes.map((r, idx) => {
      const isMix = idx === 3; // 第 4 道：混搭创意菜（已有 + 需另购）
      const ings = r.ingredients || [];
      const ownedOf = (ing) => (typeof ing.owned === "boolean" ? ing.owned : isOwned(ing.name));
      const missingCount = ings.filter((ing) => !ownedOf(ing)).length;
      const chips = ings
        .map((ing) => {
          const owned = ownedOf(ing);
          const color = owned ? "background:#e8f5e9;color:#2e7d32" : "background:#fff3e0;color:#e65100";
          const amt = ing.amount ? ` ${ing.amount}${ing.unit || ""}` : "";
          return `<span class="tag" style="${color}">${owned ? "✓" : "＋"} ${ing.name}${amt}</span>`;
        })
        .join("");
      return `
      <div class="card"${isMix ? ' style="border-color:#ffb74d;background:#fffdf6"' : ""}>
        ${isMix ? `<div class="tag" style="background:#ffe0b2;color:#e65100;margin-bottom:6px">🔥 混搭灵感${missingCount ? ` · 需补 ${missingCount} 样` : " · 部分食材需另购"}</div>` : ""}
        <b style="font-size:16px;display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap" title="${r.name}">${r.name.length > 6 ? r.name.slice(0, 6) + "…" : r.name}</b>
        <div class="muted" style="margin:3px 0 6px">${r.cookTime} 分钟 · ${r.difficulty} · ${r.calories} kcal · 蛋白 ${r.protein}g</div>
        <p style="margin:0 0 8px;color:var(--text-soft)">${r.reason}</p>
        <div>${(r.tags || []).map((t) => `<span class="tag">${t}</span>`).join("")}</div>
        <div style="display:flex;flex-wrap:wrap;gap:6px;margin-top:8px">${chips}</div>
        <div class="muted" style="margin-top:8px">🥬 ${ings.length} 种食材 · 👨‍🍳 ${(r.steps || []).length} 步</div>
        <button class="btn-block accept-btn" data-idx="${idx}" style="margin-top:12px">${isMix ? "接受混搭推荐 · 生成今餐清单" : "接受推荐 · 生成今餐清单"}</button>
      </div>`;
    }).join("");

    const refreshHtml = allowRefresh
      ? `<button id="rec-refresh" class="btn-block" style="margin-bottom:12px;background:var(--brand-50);color:var(--brand-dark);border:1px solid var(--brand-100)">🍳 换一批推荐</button>`
      : "";

    const legendHtml = recipes.length >= 4
      ? `<p class="muted" style="font-size:12px;margin:0 0 10px">🟢 冰箱已有 · 🟠 需另购（第 4 道为混搭灵感）</p>`
      : "";

    out.innerHTML = refreshHtml + detectedHtml + legendHtml + cardsHtml;

    const refreshBtn = container.querySelector("#rec-refresh");
    if (refreshBtn) refreshBtn.onclick = () => runRecommend();

    container.querySelectorAll(".accept-btn").forEach((btn) => {
      btn.onclick = () => {
        const recipe = recipes[Number(btn.dataset.idx)];
        if (!recipe) return;
        store.dispatch({ type: "MEALPLAN_CREATE", payload: recipe });
        // 接受推荐即计入开火次数（写一条日记；同日同餐别由 DIARY_ADD 去重）
        store.dispatch({
          type: "DIARY_ADD",
          payload: {
            date: formatDate(new Date()),
            mealType: inferMealType(),
            recipeName: recipe.name,
            recipeId: recipe.id,
            calories: recipe.calories,
            protein: recipe.protein,
            ingredients: (recipe.ingredients || []).map((i) => i.name).join("、"),
            source: "recommend"
          }
        });
        location.hash = "#/mealplan";
      };
    });
  }

  // 已推荐过的全部菜名（含当前展示批次）
  function historyNames() {
    const st = store.getState();
    const all = [...(st.recipes || []), ...(st.ui?.recommendResult || [])].map((r) => r.name);
    return [...new Set(all.filter(Boolean))];
  }

  // 过滤结果：历史去重 + 同批去重 + 候选池校验（skipPool 时跳过池校验）+ 同类做法限量
  function applyFilters(result, { skipPool = false } = {}) {
    const hist = new Set(historyNames().slice(-40).map(normName));
    const pool = skipPool ? null : new Set(buildCandidates(result.detectedIngredients || []).map(normName));
    const inPool = (name) => {
      const k = normName(name);
      if (!k) return false;
      if (pool.has(k)) return true;
      for (const p of pool) {
        if (p.length >= 2 && (p.includes(k) || k.includes(p))) return true;
      }
      return false;
    };
    const seen = new Set();
    const fresh = result.recipes.filter((r) => {
      const k = normName(r.name);
      if (!k || hist.has(k) || seen.has(k)) return false;
      if (pool && !inPool(r.name)) return false;
      seen.add(k);
      return true;
    });

    // 同类做法限量：汤羹、烤箱类各最多 2 道，避免整批都是汤或都是烤箱菜
    let soup = 0;
    let oven = 0;
    const balanced = fresh.filter((r) => {
      const n = r.name;
      if (/汤|羹|煲/.test(n)) {
        if (++soup > 2) return false;
      } else if (/烤|焗/.test(n)) {
        if (++oven > 2) return false;
      }
      return true;
    });
    return { balanced, dropped: result.recipes.length - balanced.length };
  }

  // 渲染推荐结果（成功 / 失败通用）：成功时先去重写入 store 再展示
  function renderResult(result, { retried = false } = {}) {
    if (!result.ok) {
      out.innerHTML = `
        <div class="card" style="border-color:var(--danger)">
          <b style="color:var(--danger)">识别未成功</b>
          <p class="muted">${result.error.message}</p>
          <p class="muted" style="font-size:12px">错误类型：${result.error.type}</p>
        </div>`;
      return;
    }

    let { balanced, dropped } = applyFilters(result);

    // 重复过多且未重试过 → 自动再请求一次
    if (balanced.length < 3 && dropped > 0 && !retried) {
      runRecommend({ retried: true });
      return;
    }
    // 重试后仍不足 3 道 → 放宽候选池校验，保证一次能给出多道菜
    if (balanced.length < 3) {
      const loose = applyFilters(result, { skipPool: true });
      if (loose.balanced.length > balanced.length) {
        balanced = loose.balanced;
        dropped = loose.dropped;
      }
    }
    if (!balanced.length) {
      out.innerHTML = `<div class="card" style="border-color:var(--warn)"><b style="color:var(--warn)">本次推荐都与之前重复，已自动丢弃</b><p class="muted">请再点一次「换一批推荐」。</p></div>`;
      return;
    }

    store.dispatch({
      type: "RECIPE_SET_RESULT",
      payload: { recipes: balanced, detectedIngredients: result.detectedIngredients }
    });
    paintResult({ recipes: balanced, detectedIngredients: result.detectedIngredients });
  }

  // 执行推荐：首次需识别图片；「换一批」直接复用上一轮识别出的食材（纯文本，不再次识别）
  async function runRecommend({ retried = false } = {}) {
    await ensureLibrary();
    const st = store.getState();
    const prevDetected = st.ui?.recommendDetected || [];
    const prevNames = (st.ui?.recommendResult || []).map((r) => r.name);
    // 只有「图片没换过」且「已有上一轮结果」才算换一批；换新图后必须重新识别
    const isRefresh = !imageDirty && prevNames.length > 0;
    const hist = historyNames();
    const candidates = buildCandidates(prevDetected);

    if (isRefresh && prevDetected.length) {
      // 排除历史上推荐过的所有菜名（不只上一批），并随机指定一个差异化侧重
      // 侧重轮换：排除上一批用过的，保证不连续出现同类型（如连续两批烤箱菜）
      const pool = FOCUS_POOL.filter((f) => f !== lastFocus);
      const focus = pool[Math.floor(Math.random() * pool.length)];
      lastFocus = focus;
      out.innerHTML = skeletonCards(2, `🍳 沿用上次识别的食材（${prevDetected.join("、")}）· 本批侧重：${focus}`);
      goBtn.disabled = true;
      const refreshBtn = container.querySelector("#rec-refresh");
      if (refreshBtn) refreshBtn.disabled = true;
      const result = await recommendFromIngredients({
        ingredients: prevDetected,
        exclude: hist.slice(-15),
        scene: currentScene,
        budget: currentBudget,
        focus,
        candidates
      });
      goBtn.disabled = false;
      renderResult(result, { retried });
      return;
    }

    // 首次，或上一轮没识别出食材 → 需要重新识别图片
    if (!compressedImg) {
      out.innerHTML = `<p style="color:var(--danger)">请先上传一张照片。</p>`;
      return;
    }
    batchCount++;
    imageDirty = false; // 本轮已按这张图处理
    out.innerHTML = skeletonCards(2, "🔍 正在看照片里的食材");
    goBtn.disabled = true;
    const refreshBtn = container.querySelector("#rec-refresh");
    if (refreshBtn) refreshBtn.disabled = true;

    const result = await recommend({ imageBase64: compressedImg, scene: currentScene, budget: currentBudget, exclude: hist.slice(-15), candidates });
    goBtn.disabled = false;
    renderResult(result, { retried });
  }

  goBtn.onclick = () => runRecommend();

  // 页面重进时恢复上次推荐结果（数据存在 store.ui，不重复写库）
  const savedRecipes = state.ui?.recommendResult;
  if (Array.isArray(savedRecipes) && savedRecipes.length) {
    // 换一批基于已识别的食材，无需图片，因此始终提供该按钮
    batchCount = 1;
    paintResult(
      { recipes: savedRecipes, detectedIngredients: state.ui?.recommendDetected || [] },
      { allowRefresh: true }
    );
  }
}
'@
Write-File "src/modules/mealplan/index.js" @'
import { computeGaps } from "../../services/purchaseService.js";
import { formatDate, inferMealType } from "../../utils/date.js";
import { PRICE_SOURCES, priceInfo } from "../../data/foodPrices.js";

const DIFFICULTY_LABEL = { easy: "简单", medium: "中等", hard: "较难" };

export function renderMealplan(container, state, store) {
  const recipe = state.ui?.selectedRecipe;

  // 空状态：尚未接受推荐
  if (!recipe) {
    container.innerHTML = `
      <div class="card">
        <div class="empty">
          <span class="ic">📋</span>
          <div class="t">还没有今餐清单</div>
          <div class="s">去荐菜页上传照片，选一道菜并点「接受推荐」</div>
          <a href="#/" class="btn" style="display:inline-block;margin-top:14px">去荐菜</a>
        </div>
      </div>`;
    return;
  }

  const inventory = state.inventory || [];
  const ingredients = recipe.ingredients || [];
  const gaps = computeGaps(ingredients, inventory);
  const totalGapCost = gaps.reduce((sum, g) => sum + (g.estPrice || 0), 0);

  // 食材用量：逐项比对当前库存，标注「充足 / 缺口」
  const ingredientRows = ingredients.length
    ? ingredients
        .map((ing) => {
          const have = inventory.filter((i) => i.name === ing.name).reduce((s, i) => s + (i.quantity || 0), 0);
          const need = Number(ing.amount) || 0;
          const enough = have >= need;
          const shortage = Math.max(0, need - have);
          const statusTag = enough
            ? `<span class="tag">库存充足</span>`
            : `<span class="tag warn">缺 ${shortage}${ing.unit || ""}</span>`;
          return `
            <div class="mp-row">
              <span class="mp-name">${ing.name}</span>
              <span class="mp-amt">${need} ${ing.unit || ""}</span>
              ${statusTag}
            </div>`;
        })
        .join("")
    : `<p class="muted">AI 未返回这道菜的食材明细</p>`;

  // 制作步骤
  const stepsHtml = (recipe.steps || []).length
    ? recipe.steps.map((s, i) => `<li>${s}</li>`).join("")
    : `<li class="muted">AI 未返回这道菜的制作步骤</li>`;

  // 采购缺口清单（价格悬浮可看各买菜渠道报价）
  const gapRows = gaps.length
    ? gaps
        .map((g) => {
          const p = priceInfo(g.name);
          const tip = p.matched
            ? `${p.sources.map((s) => `${s.source} ¥${s.price}`).join(" · ")}（每${p.unit}）`
            : "未收录该食材，按参考均价估算";
          return `
          <div class="mp-row">
            <span class="mp-name">${g.name}</span>
            <span class="mp-amt">需 ${g.needAmount}${g.unit || ""} · 已有 ${g.haveAmount}${g.unit || ""}</span>
            <span class="tag warn">缺 ${g.gapAmount}${g.unit || ""}</span>
            <span class="mp-price" title="${tip}">≈ ¥${(g.estPrice || 0).toFixed(1)}</span>
          </div>`;
        })
        .join("")
    : `<div class="empty"><span class="ic">✅</span><div class="t">库存齐全</div><div class="s">这道菜所需食材都在冰箱里，无需采购</div></div>`;

  const gapTotal = gaps.length
    ? `<div class="mp-total">预计采购金额 ≈ <b>¥${totalGapCost.toFixed(1)}</b></div>
       <div class="muted" style="font-size:12px;margin-top:6px">参考 ${PRICE_SOURCES.join(" / ")} 公开价（非实时），悬浮单行价格可看各渠道报价</div>`
    : "";

  container.innerHTML = `
    <div class="card">
      <h3><span class="ic">📋</span>今餐清单</h3>
      <div class="mp-head">
        <b class="mp-title">${recipe.name}</b>
        <div class="muted">${recipe.cookTime} 分钟 · ${DIFFICULTY_LABEL[recipe.difficulty] || recipe.difficulty} · ${recipe.calories} kcal · 蛋白 ${recipe.protein}g</div>
        <div style="margin-top:6px">${(recipe.tags || []).map((t) => `<span class="tag">${t}</span>`).join("")}</div>
      </div>
    </div>

    <div class="card">
      <h3><span class="ic">🥬</span>食材用量</h3>
      <div class="mp-list">${ingredientRows}</div>
    </div>

    <div class="card">
      <h3><span class="ic">👨‍🍳</span>制作步骤</h3>
      <ol class="mp-steps">${stepsHtml}</ol>
    </div>

    <div class="card">
      <h3><span class="ic">🛒</span>采购缺口清单</h3>
      <div class="mp-list">${gapRows}</div>
      ${gapTotal}
      <div class="mp-actions">
        ${gaps.length ? `<button id="mp-inbound" class="btn-block">一键补齐缺口（入库）</button>` : ""}
        <button id="mp-consume" class="btn-block" style="margin-top:8px">开始制作（扣减库存）</button>
        <a href="#/" class="btn-block mp-back">返回荐菜</a>
      </div>
    </div>
  `;

  // 一键补齐缺口：把缺失食材入库（复用 INVENTORY_INBOUND），随后重渲染刷新缺口
  const inboundBtn = container.querySelector("#mp-inbound");
  if (inboundBtn) {
    inboundBtn.onclick = () => {
      store.dispatch({ type: "INVENTORY_INBOUND", payload: gaps });
      renderMealplan(container, store.getState(), store);
    };
  }

  // 开始制作：按食材名 FEFO 扣减库存（复用 INVENTORY_CONSUME），同时写日记（DIARY_ADD）
  const consumeBtn = container.querySelector("#mp-consume");
  if (consumeBtn) {
    consumeBtn.onclick = () => {
      store.dispatch({
        type: "INVENTORY_CONSUME",
        payload: ingredients.map((i) => ({ name: i.name, amount: Number(i.amount) || 0 }))
      });
      store.dispatch({
        type: "DIARY_ADD",
        payload: {
          date: formatDate(new Date()),
          mealType: inferMealType(),
          recipeName: recipe.name,
          recipeId: recipe.id,
          calories: recipe.calories,
          protein: recipe.protein,
          ingredients: ingredients.map((i) => i.name).join("、")
        }
      });
      renderMealplan(container, store.getState(), store);
      const btn = container.querySelector("#mp-consume");
      if (btn) {
        btn.textContent = "✅ 已开始制作，库存已扣减 · 日记已记录";
        btn.disabled = true;
      }
    };
  }
}
'@

Write-File "src/modules/inventory/index.js" @'
import { daysLeft, formatDate } from "../../utils/date.js";
import { openModal } from "../../components/Modal.js";
import { compressImage } from "../../utils/image.js";
import { recognizeInventory, recommendFromInventory } from "../../services/glmService.js";
import { computeGaps } from "../../services/purchaseService.js";
import { skeletonLines } from "../../components/Skeleton.js";

const CATEGORIES = ["蔬菜", "肉蛋", "水果", "主食", "调料", "其他"];
const STORAGE_OPTS = [
  { value: "fridge", label: "冷藏" },
  { value: "freezer", label: "冷冻" },
  { value: "pantry", label: "常温" }
];
const UNIT_SUGGEST = ["个", "斤", "盒", "袋", "瓶", "包", "g", "kg", "ml", "L"];

function storageLabel(s) {
  return { fridge: "冷藏", freezer: "冷冻", pantry: "常温" }[s] || s || "";
}

const MAX_FILE_BYTES = 10 * 1024 * 1024;

export function renderInventory(container, state, store) {
  const threshold = state.settings?.expiryThresholdDays ?? 3;
  let invCategoryFilter = null; // null = 全部

  const filterChips = [null, ...CATEGORIES];
  const filterHTML = filterChips
    .map((c) => `<span class="chip${c === invCategoryFilter ? " active" : ""}" data-cat="${c ?? ""}">${c ?? "全部"}</span>`)
    .join("");

  container.innerHTML = `
    <div class="card">
      <h3><span class="ic">🧊</span>库存管理</h3>
      <div class="inv-add-bar">
        <button id="inv-photo" class="btn">📷 拍照识别入库</button>
        <button id="inv-add" class="btn">✏️ 手动添加</button>
        <button id="inv-purchase" class="btn">🍳 能做什么菜</button>
      </div>
      <div class="inv-filter-bar chips">${filterHTML}</div>
      <input type="file" accept="image/*" id="inv-file" class="hidden-file" />
      <div id="inv-msg"></div>
      <div id="inv-list"></div>
    </div>`;

  const fileInput = container.querySelector("#inv-file");
  const msgEl = container.querySelector("#inv-msg");

  const showMsg = (html) => { msgEl.innerHTML = html; };
  const clearMsg = () => { msgEl.innerHTML = ""; };

  // 拍照识别入库
  container.querySelector("#inv-photo").onclick = () => fileInput.click();
  fileInput.onchange = async () => {
    const file = fileInput.files[0];
    fileInput.value = "";
    if (!file) return;
    if (file.size > MAX_FILE_BYTES) {
      showMsg(`<p style="color:var(--danger)">图片过大（${(file.size / 1024 / 1024).toFixed(1)}MB），请选 ≤10MB 的图片</p>`);
      return;
    }
    showMsg(skeletonLines(3, "📷 正在识别照片里的食材"));
    try {
      const compressed = await compressImage(file, { maxSize: 1024, quality: 0.8 });
      const result = await recognizeInventory({ imageBase64: compressed });
      if (!result.ok) {
        showMsg(`<p style="color:var(--danger)">识别失败：${result.error.message}</p>`);
        return;
      }
      clearMsg();
      openConfirmItems(result.items);
    } catch (e) {
      showMsg(`<p style="color:var(--danger)">图片处理失败，请重试</p>`);
    }
  };

  // 手动添加
  container.querySelector("#inv-add").onclick = () => openItemForm(null);

  // 采购建议
  container.querySelector("#inv-purchase").onclick = () => openPurchaseAssistant();

  // 分类筛选 chip 点击
  container.querySelector(".inv-filter-bar").addEventListener("click", (e) => {
    const chip = e.target.closest(".chip");
    if (!chip) return;
    const v = chip.dataset.cat;
    invCategoryFilter = v ? v : null;
    renderList();
  });

  // === 列表渲染（操作后只刷新此区域） ===
  function renderList() {
    const listEl = container.querySelector("#inv-list");
    // 先按分类过滤：默认「全部」不显示常备调料，进「调料」分类才可见
    let filtered = store.getState().inventory || [];
    if (invCategoryFilter) filtered = filtered.filter((i) => i.category === invCategoryFilter);
    else filtered = filtered.filter((i) => !i.isPantry);
    // 过期置底，其他按剩余天数升序
    const sorted = [...filtered].sort((a, b) => {
      const aExp = !!a.isExpired;
      const bExp = !!b.isExpired;
      if (aExp !== bExp) return aExp ? 1 : -1;
      return daysLeft(a.expiryDate) - daysLeft(b.expiryDate);
    });

    // 更新 chip active 状态
    const chips = container.querySelectorAll(".inv-filter-bar .chip");
    chips.forEach((c) => {
      const v = c.dataset.cat;
      c.classList.toggle("active", v ? v === invCategoryFilter : invCategoryFilter === null);
    });

    if (!sorted.length) {
      const tip = invCategoryFilter ? `当前分类没有食材，试试「全部」` : `拍照识别或手动添加，开始记录你的食材`;
      listEl.innerHTML = `<div class="empty"><span class="ic">🧊</span><div class="t">${invCategoryFilter ? `${invCategoryFilter}空空如也` : "冰箱空空如也"}</div><div class="s">${tip}</div></div>`;
      return;
    }
    listEl.innerHTML = sorted
      .map((i) => {
        const d = daysLeft(i.expiryDate);
        const isExp = !!i.isExpired || d < 0;
        let cls = "", txt = `剩 ${d} 天`;
        if (isExp) { cls = "danger"; txt = "已过期"; }
        else if (d <= threshold) { cls = "warn"; txt = `剩 ${d} 天 · 临期`; }
        const disabledOps = isExp ? `<button class="inv-op disabled" disabled>用掉</button>` : `<button class="inv-op" data-act="consume" data-id="${i.id}">用掉</button>`;
        return `
          <div class="inv-item${isExp ? " inv-expired" : ""}" data-id="${i.id}">
            <div class="inv-info">
              <div class="name">${i.name}${isExp ? " · 已过期" : ""}${i.isPantry ? " · 常备" : ""}</div>
              <div class="meta">× ${i.quantity}${i.unit || ""} · ${i.category || ""} · ${storageLabel(i.storage)}</div>
            </div>
            <span class="tag ${cls}">${txt}</span>
            <div class="inv-ops">
              <button class="inv-op" data-act="edit" data-id="${i.id}">编辑</button>
              ${disabledOps}
              <button class="inv-op danger" data-act="expire" data-id="${i.id}">过期</button>
              <button class="inv-op danger" data-act="delete" data-id="${i.id}">删除</button>
            </div>
          </div>`;
      })
      .join("");

    listEl.querySelectorAll(".inv-op[data-act]").forEach((btn) => {
      btn.onclick = () => handleOp(btn.dataset.act, btn.dataset.id);
    });
  }

  function handleOp(act, id) {
    const item = (store.getState().inventory || []).find((i) => i.id === id);
    if (!item) return;
    if (act === "edit") {
      openItemForm(item);
    } else if (act === "consume") {
      if (item.isExpired) { alert("「" + item.name + "」已过期，不能用了"); return; }
      const rest = (item.quantity || 0) - 1;
      if (rest <= 0) store.dispatch({ type: "INVENTORY_REMOVE", payload: { id } });
      else store.dispatch({ type: "INVENTORY_UPDATE", payload: { id, patch: { quantity: rest, usedAmount: (item.usedAmount || 0) + 1 } } });
      renderList();
    } else if (act === "expire") {
      if (item.isExpired) { alert("「" + item.name + "」已经标记为过期"); return; }
      if (!confirm(`确认「${item.name}」已过期损耗？`)) return;
      store.dispatch({ type: "INVENTORY_UPDATE", payload: { id, patch: { isExpired: true, quantity: 0, wastedAmount: (item.wastedAmount || 0) + (item.quantity || 0) } } });
      renderList();
    } else if (act === "delete") {
      if (!confirm(`确认删除「${item.name}」？`)) return;
      store.dispatch({ type: "INVENTORY_REMOVE", payload: { id } });
      renderList();
    }
  }

  // === 手动添加 / 编辑 表单 ===
  function openItemForm(item) {
    const isEdit = !!item;
    const today = formatDate(new Date());
    const defaultExpiry = item?.expiryDate || formatDate(new Date(Date.now() + 3 * 86400000));
    const av = item?.approxValue ?? "";
    const au = item?.approxUnit || "";
    const content = `
      <div class="form-grid">
        <div class="form-row">
          <label>食材名称</label>
          <input type="text" id="f-name" value="${(item?.name || "").replace(/"/g, "&quot;")}" placeholder="如：西红柿" />
        </div>
        <div class="form-row form-row-2">
          <div><label>数量</label><input type="number" id="f-qty" value="${item?.quantity ?? 1}" min="0" step="0.1" /></div>
          <div><label>单位</label><input type="text" id="f-unit" value="${(item?.unit || "").replace(/"/g, "&quot;")}" placeholder="个/斤/盒" list="unit-list" /><datalist id="unit-list">${UNIT_SUGGEST.map((u) => `<option value="${u}">`).join("")}</datalist></div>
        </div>
        <div class="form-row form-row-2">
          <div><label>估算重/体积（每份）</label><input type="number" id="f-approx" value="${av}" placeholder="如 150" min="0" step="1" /></div>
          <div><label>单位</label>
            <select id="f-approx-unit">
              <option value=""${!au ? " selected" : ""}>不填</option>
              <option value="g"${au === "g" ? " selected" : ""}>克 (g)</option>
              <option value="ml"${au === "ml" ? " selected" : ""}>毫升 (ml)</option>
              <option value="count"${au === "count" ? " selected" : ""}>计数 (个)</option>
            </select>
          </div>
        </div>
        <div class="form-row">
          <label>分类</label>
          <select id="f-cat">${CATEGORIES.map((c) => `<option value="${c}"${c === (item?.category || "蔬菜") ? " selected" : ""}>${c}</option>`).join("")}</select>
        </div>
        <div class="form-row">
          <label>存放位置</label>
          <select id="f-storage">${STORAGE_OPTS.map((s) => `<option value="${s.value}"${s.value === (item?.storage || "fridge") ? " selected" : ""}>${s.label}</option>`).join("")}</select>
        </div>
        <div class="form-row">
          <label>保质期至</label>
          <input type="date" id="f-expiry" value="${defaultExpiry}" />
        </div>
        <div class="form-row">
          <label style="display:flex;align-items:center;gap:8px;cursor:pointer;font-size:13px">
            <input type="checkbox" id="f-pantry" ${item?.isPantry ? "checked" : ""} style="width:auto;margin:0" />
            标记为常备调料（不占库存列表、不计临期、不进采购缺口）
          </label>
        </div>
      </div>`;
    openModal({
      title: isEdit ? "编辑食材" : "手动添加食材",
      content,
      confirmText: isEdit ? "保存" : "添加",
      onConfirm: (modal) => {
        const name = modal.querySelector("#f-name").value.trim();
        const qty = Number(modal.querySelector("#f-qty").value);
        if (!name) { alert("请填写食材名称"); return false; }
        if (!Number.isFinite(qty) || qty <= 0) { alert("数量需大于 0"); return false; }
        const approxVal = Number(modal.querySelector("#f-approx").value);
        const approxUnit = modal.querySelector("#f-approx-unit").value;
        const isPantry = modal.querySelector("#f-pantry").checked;
        const data = {
          name,
          quantity: qty,
          unit: modal.querySelector("#f-unit").value.trim(),
          // 常备调料统一归入「调料」，便于在调料分类下管理
          category: isPantry ? "调料" : modal.querySelector("#f-cat").value,
          storage: modal.querySelector("#f-storage").value,
          expiryDate: modal.querySelector("#f-expiry").value || today,
          approxValue: Number.isFinite(approxVal) && approxVal > 0 ? approxVal : null,
          approxUnit,
          isPantry
        };
        if (isEdit) {
          store.dispatch({ type: "INVENTORY_UPDATE", payload: { id: item.id, patch: data } });
        } else {
          store.dispatch({ type: "INVENTORY_ADD", payload: { ...data, source: "manual", purchaseDate: today, usedAmount: 0, wastedAmount: 0, tags: [] } });
        }
        renderList();
      }
    });
  }

  // === 拍照识别结果确认（可编辑后批量入库） ===
  function openConfirmItems(items) {
    const today = formatDate(new Date());
    const approxUnitOpts = ['', 'g', 'ml', 'count'];
    const rows = items
      .map((it, idx) => {
        const expDate = formatDate(new Date(Date.now() + (it.expiryDays || 3) * 86400000));
        const av = it.approxValue ?? "";
        const au = it.approxUnit || "";
        return `
          <div class="conf-row" data-idx="${idx}">
            <input type="text" class="conf-name" value="${String(it.name).replace(/"/g, "&quot;")}" />
            <input type="number" class="conf-qty" value="${it.quantity}" min="0" step="0.1" />
            <input type="text" class="conf-unit" value="${String(it.unit || "").replace(/"/g, "&quot;")}" placeholder="单位" />
            <input type="number" class="conf-avalue" value="${av}" placeholder="如 150" min="0" step="1" />
            <select class="conf-aunit">${approxUnitOpts.map((u) => `<option value="${u}"${u === au ? " selected" : ""}>${u || "—"}</option>`).join("")}</select>
            <input type="date" class="conf-exp" value="${expDate}" />
            <button type="button" class="conf-del" title="移除">✕</button>
          </div>`;
      })
      .join("");
    const content = `
      <p class="muted" style="margin:0 0 10px">AI 识别到 ${items.length} 项，核对调整后入库（估算重/体积用于采购缺口换算，不填也可）：</p>
      <div class="conf-head"><span>食材</span><span>数量</span><span>单位</span><span>估算</span><span></span><span>保质期</span><span></span></div>
      <div id="conf-rows">${rows}</div>`;
    const modal = openModal({
      title: "确认入库食材",
      content,
      confirmText: `全部入库（${items.length}）`,
      onConfirm: (m) => {
        const out = [];
        m.querySelectorAll(".conf-row").forEach((r) => {
          const name = r.querySelector(".conf-name").value.trim();
          const qty = Number(r.querySelector(".conf-qty").value);
          if (!name || !Number.isFinite(qty) || qty <= 0) return;
          const orig = items[Number(r.dataset.idx)] || {};
          const aval = Number(r.querySelector(".conf-avalue").value);
          const aunit = r.querySelector(".conf-aunit").value;
          out.push({
            name,
            quantity: qty,
            unit: r.querySelector(".conf-unit").value.trim(),
            category: orig.category || "其他",
            storage: orig.storage || "fridge",
            expiryDate: r.querySelector(".conf-exp").value || today,
            approxValue: Number.isFinite(aval) && aval > 0 ? aval : null,
            approxUnit: aunit
          });
        });
        if (!out.length) { alert("没有可入库的食材"); return false; }
        store.dispatch({ type: "INVENTORY_BATCH_ADD", payload: out });
        renderList();
      }
    });
    modal.el.querySelectorAll(".conf-del").forEach((b) => {
      b.onclick = () => b.closest(".conf-row").remove();
    });
  }

  // === 采购建议助手（按现有库存反推能做的菜） ===
  function openPurchaseAssistant() {
    const invAll = store.getState().inventory || [];
    // 只用可用食材：排除已过期与常备调料
    const usable = invAll.filter((i) => !i.isPantry && !i.isExpired);
    const names = [...new Set(usable.map((i) => i.name).filter(Boolean))];

    const chipsHtml = names.length
      ? names.map((n) => `<span class="chip">${n}</span>`).join("")
      : `<span class="muted">库存为空，先入库一些食材</span>`;

    const content = `
      <p class="muted" style="margin:0 0 8px">用当前库存反推能做的菜，不需要再选菜谱。</p>
      <div class="chips" style="margin-bottom:12px">${chipsHtml}</div>
      <div id="p-result"><p class="muted">点下方「开始分析」，让 AI 看看这些食材能做什么。</p></div>`;

    let busy = false;
    const modal = openModal({
      title: "能做什么菜（按库存反推）",
      content,
      confirmText: "开始分析",
      onConfirm: async (m) => {
        if (busy) return false;
        if (!names.length) { alert("库存为空，先入库一些食材"); return false; }
        busy = true;
        const resultEl = m.querySelector("#p-result");
        resultEl.innerHTML = skeletonLines(2, "🤖 正在按库存搭配菜谱");
        const res = await recommendFromInventory({ names });
        busy = false;
        if (!res.ok) {
          resultEl.innerHTML = `<p style="color:var(--danger)">生成失败：${res.error.message}</p>`;
          return false;
        }
        resultEl.innerHTML = res.recipes
          .map((r, i) => {
            const gaps = computeGaps(r.ingredients || [], usable);
            const badge = gaps.length === 0
              ? `<span class="tag" style="color:var(--brand-dark)">✅ 可直接做</span>`
              : `<span class="tag warn">差 ${gaps.length} 样</span>`;
            const gapHtml = gaps.length
              ? `<div class="muted" style="margin-top:6px">缺：${gaps.map((g) => `${g.name} ${g.gapAmount}${g.gapUnit || g.unit || ""}`).join("、")}</div>
                 <button class="btn-block" style="margin-top:8px;background:var(--brand-50);color:var(--brand-dark)" data-buy="${i}">把缺的食材补入库存</button>`
              : "";
            return `<div class="card" style="text-align:left">
              <div style="display:flex;justify-content:space-between;align-items:center;gap:8px">
                <b>${r.name}</b>${badge}
              </div>
              <div class="muted" style="margin:4px 0">${r.cookTime} 分钟 · ${r.calories} kcal · 蛋白 ${r.protein}g</div>
              <p class="muted" style="margin:0">${r.reason || ""}</p>
              ${gapHtml}
            </div>`;
          })
          .join("");
        resultEl.querySelectorAll("[data-buy]").forEach((btn) => {
          btn.onclick = () => {
            const r = res.recipes[Number(btn.dataset.buy)];
            const gaps = computeGaps(r.ingredients || [], usable);
            if (!gaps.length) return;
            store.dispatch({ type: "INVENTORY_INBOUND", payload: gaps });
            modal.close();
            renderList();
          };
        });
        return false;
      }
    });
  }

  renderList();
}
'@

Write-File "src/modules/diary/index.js" @'
import { last7Days, formatDate } from "../../utils/date.js";
import { renderBarChart } from "../../components/BarChart.js";

export function renderDiary(container, state) {
  container.innerHTML = `<div class="card"><h3>近 7 天开火次数</h3><div id="week-bar"></div></div>
    <div class="card"><h3>最近记录</h3>${state.diary.slice(-5).reverse().map((d) => `<div>${formatDate(d.date)} ${d.mealType} · ${d.recipeName || "—"}</div>`).join("") || "<p class='muted'>还没有记录</p>"}</div>`;
  const days = last7Days();
  const counts = days.map((d) => ({ label: d.slice(5), value: state.diary.filter((x) => x.date === d).length }));
  renderBarChart(container.querySelector("#week-bar"), { data: counts });
}'@

Write-File "src/modules/dashboard/index.js" @'
import { renderStackedBar } from "../../components/StackedBar.js";
import { renderBarChart } from "../../components/BarChart.js";
import { daysLeft, last7Days, formatDate } from "../../utils/date.js";

export function renderDashboard(container, state) {
  const inv = state.inventory || [];
  const diary = state.diary || [];
  const threshold = state.settings?.expiryThresholdDays ?? 3;

  // —— 核心指标（区分有效 vs 已过期；常备调料不计入）——
  const activeItems = inv.filter((i) => !i.isExpired && !i.isPantry);
  const expiredItems = inv.filter((i) => !i.isPantry && (i.isExpired || daysLeft(i.expiryDate) < 0));
  const expiringItems = activeItems.filter((i) => {
    const d = daysLeft(i.expiryDate);
    return d >= 0 && d <= threshold;
  });
  const used = inv.reduce((s, i) => s + (i.usedAmount || 0), 0);
  const wasted = inv.reduce((s, i) => s + (i.wastedAmount || 0), 0);

  // —— 近 7 天开火（与日记联动）——
  const days = last7Days();
  const weekFireData = days.map((d) => ({
    label: d.slice(5),
    value: diary.filter((x) => x.date === d).length
  }));

  // —— 分类分布（与库存联动；归一化历史英文分类 + 固定顺序）——
  const CAT_ORDER = ["蔬菜", "肉蛋", "水果", "主食", "调料", "其他"];
  const CAT_ALIAS = { veg: "蔬菜", vegetable: "蔬菜", meat: "肉蛋", egg: "肉蛋", fruit: "水果", staple: "主食", seasoning: "调料", condiment: "调料", other: "其他" };
  const catCount = new Map();
  activeItems.forEach((i) => {
    const raw = i.category || "其他";
    const c = CAT_ALIAS[raw] || raw;
    catCount.set(c, (catCount.get(c) || 0) + 1);
  });
  const catData = [...catCount.entries()]
    .sort((a, b) => {
      const ia = CAT_ORDER.indexOf(a[0]);
      const ib = CAT_ORDER.indexOf(b[0]);
      return (ia < 0 ? 99 : ia) - (ib < 0 ? 99 : ib);
    })
    .map(([label, value]) => ({ label, value }));

  // —— 今日 / 临期明细 ——
  const todayStr = formatDate(new Date());
  const itemsDueToday = activeItems.filter((i) => i.expiryDate === todayStr);
  const expiringHtml = expiringItems.length
    ? expiringItems
        .map((i) => {
          const d = daysLeft(i.expiryDate);
          const warnCls = i.expiryDate === todayStr ? "danger" : "warn";
          return `<div class="inv-item"><div class="inv-info"><div class="name">${i.name}</div><div class="meta">× ${i.quantity}${i.unit || ""} · ${i.category || ""}</div></div><span class="tag ${warnCls}">剩 ${d} 天${i.expiryDate === todayStr ? " · 今天到期" : ""}</span></div>`;
        })
        .join("")
    : `<p class="muted">没有即将临期的食材 🎉</p>`;

  // —— 日记最近 5 条 ——
  const recentDiary = [...diary].reverse().slice(0, 5);
  const diaryHtml = recentDiary.length
    ? recentDiary
        .map(
          (d) => `
          <div style="padding:8px 0;border-bottom:1px dashed var(--border-soft)">
            <b>${d.recipeName || "未命名"}</b>
            <span class="muted" style="margin-left:8px">${d.mealType || ""} · ${formatDate(d.date)}</span>
            ${d.calories ? `<span class="muted" style="margin-left:8px">${d.calories} kcal${d.protein ? " · 蛋白 " + d.protein + "g" : ""}</span>` : ""}
          </div>`
        )
        .join("")
    : `<p class="muted">还没有做过饭。去「今餐清单」点「开始制作」会自动记一笔～</p>`;

  container.innerHTML = `
    <div class="stat-grid">
      <div class="stat-card"><div class="num">${activeItems.length}</div><div class="lbl">有效食材</div></div>
      <div class="stat-card"><div class="num ${expiringItems.length ? "warn" : ""}">${expiringItems.length}</div><div class="lbl">即将临期</div></div>
      <div class="stat-card"><div class="num ${expiredItems.length ? "danger" : ""}">${expiredItems.length}</div><div class="lbl">已过期</div></div>
    </div>

    <div class="card">
      <h3><span class="ic">📈</span>近 7 天开火</h3>
      <p class="muted">合计 ${diary.length} 次 · 今天 ${weekFireData[weekFireData.length - 1].value} 次</p>
      <div id="week-fire-bar"></div>
    </div>

    <div class="card">
      <h3><span class="ic">🥗</span>分类分布</h3>
      ${
        catData.length
          ? `<div id="cat-bar" class="bar-chart"></div>`
          : `<p class="muted">库存为空，暂无分类数据</p>`
      }
    </div>

    <div class="card">
      <h3><span class="ic">⚠️</span>今日 / 临期明细</h3>
      <div>${expiringHtml}</div>
    </div>

    <div class="card">
      <h3><span class="ic">📝</span>最近饮食日记</h3>
      <div>${diaryHtml}</div>
    </div>

    <div class="card">
      <h3><span class="ic">📉</span>用量率看板</h3>
      <p class="muted">已用 ${used} · 浪费 ${wasted}</p>
      <div id="stacked"></div>
    </div>
  `;

  renderBarChart(container.querySelector("#week-fire-bar"), { data: weekFireData });
  if (catData.length) renderBarChart(container.querySelector("#cat-bar"), { data: catData });
  renderStackedBar(container.querySelector("#stacked"), { used, wasted });
}
'@

Write-File "src/modules/nutrition/index.js" @'
import { renderBarChart } from "../../components/BarChart.js";
import { computeCarbon } from "../../services/nutritionService.js";
import { formatDate, last7Days } from "../../utils/date.js";

const MEAL_LABEL = {
  breakfast: "早餐",
  lunch: "午餐",
  dinner: "晚餐",
  snack: "加餐"
};

// 估算一条库存的重量（kg）：优先用「估算重/体积」，否则按单位换算
function estimateKg(item) {
  const q = Number(item.quantity) || 0;
  if (q <= 0) return 0;
  const av = Number(item.approxValue) || 0;
  const au = item.approxUnit;
  if (av > 0 && au === "g") return (q * av) / 1000;
  if (av > 0 && au === "ml") return (q * av) / 1000;
  if (av > 0 && au === "count") return q * av * 0.1;
  const u = String(item.unit || "").toLowerCase();
  if (u === "kg") return q;
  if (u === "斤") return q * 0.5;
  if (u === "两") return q * 0.05;
  if (u === "g" || u === "克") return q / 1000;
  if (["ml", "毫升", "l", "升"].includes(u)) return q / 1000;
  if (["个", "只", "根", "条", "粒", "片", "块", "count"].includes(u)) return q * 0.1;
  if (["袋", "盒", "瓶", "包"].includes(u)) return q * 0.25;
  return q * 0.1;
}

const ROW_STYLE =
  "display:flex;justify-content:space-between;align-items:center;gap:10px;padding:8px 0;border-bottom:1px dashed rgba(0,0,0,0.08);font-size:13px";

export function renderNutrition(container, state) {
  const diary = state.diary || [];
  const inv = (state.inventory || []).filter((i) => !i.isPantry);
  const today = formatDate(new Date());

  // —— 今日营养（来自日记）——
  const todayMeals = diary.filter((d) => d.date === today);
  const calories = Math.round(todayMeals.reduce((s, d) => s + (Number(d.calories) || 0), 0));
  const protein = Math.round(todayMeals.reduce((s, d) => s + (Number(d.protein) || 0), 0));

  // —— 近 7 天热量趋势（来自日记）——
  const days = last7Days();
  const calData = days.map((d) => ({
    label: d.slice(5),
    value: Math.round(diary.filter((x) => x.date === d).reduce((s, x) => s + (Number(x.calories) || 0), 0))
  }));

  // —— 库存碳足迹（来自库存）——
  const rows = inv
    .map((i) => {
      const kg = estimateKg(i);
      const wastedKg = estimateKg({ ...i, quantity: Number(i.wastedAmount) || 0 });
      const { carbon, factors } = computeCarbon(i.name, kg, wastedKg);
      return { name: i.name, kg, carbon, source: factors.source };
    })
    .filter((r) => r.carbon > 0)
    .sort((a, b) => b.carbon - a.carbon);
  const topCarbon = rows.slice(0, 5);
  const totalCarbon = rows.reduce((s, r) => s + r.carbon, 0);

  // —— 最近饮食明细（来自日记）——
  const recent = [...diary]
    .sort((a, b) => (b.createdAt || 0) - (a.createdAt || 0))
    .slice(0, 8);

  container.innerHTML = `
    <div class="card">
      <h3>营养 / 碳足迹账本</h3>
      <p class="muted" style="margin:2px 0 0;font-size:12px">数据实时来自「饮食日记」与「库存」，无需手动录入。</p>
    </div>
    <div class="stat-grid">
      <div class="stat-card"><div class="num">${calories}</div><div class="lbl">今日热量 kcal</div></div>
      <div class="stat-card"><div class="num">${protein}</div><div class="lbl">今日蛋白质 g</div></div>
      <div class="stat-card"><div class="num">${todayMeals.length}</div><div class="lbl">今日开火次数</div></div>
      <div class="stat-card"><div class="num">${totalCarbon.toFixed(1)}</div><div class="lbl">库存碳足迹 kg CO₂e</div></div>
    </div>
    <div class="card">
      <h3>近 7 天热量</h3>
      <div id="nut-cal-chart"></div>
      ${calData.every((d) => !d.value) ? `<p class="muted" style="font-size:12px">还没有饮食记录：去今餐清单点「开始制作」，或在荐菜页接受推荐。</p>` : ""}
    </div>
    <div class="card">
      <h3>最近饮食明细</h3>
      ${
        recent.length
          ? recent
              .map(
                (d) => `<div style="${ROW_STYLE}">
                  <span class="muted" style="flex:0 0 96px">${d.date.slice(5)} · ${MEAL_LABEL[d.mealType] || d.mealType || "用餐"}</span>
                  <b style="flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${d.recipeName || "未命名"}</b>
                  <span class="muted">${Math.round(d.calories || 0)} kcal · 蛋白 ${Math.round(d.protein || 0)}g</span>
                </div>`
              )
              .join("")
          : `<p class="muted">暂无记录。在「今餐清单」点开始制作后，这里会自动出现。</p>`
      }
    </div>
    <div class="card">
      <h3>库存碳足迹 Top 5</h3>
      ${
        topCarbon.length
          ? topCarbon
              .map(
                (r) => `<div style="${ROW_STYLE}">
                  <b style="flex:1">${r.name}</b>
                  <span class="muted">约 ${r.kg.toFixed(2)} kg</span>
                  <span style="color:var(--brand);font-weight:600">${r.carbon.toFixed(2)} kg CO₂e</span>
                  <span class="tag" title="系数来源：${r.source}">${r.source}</span>
                </div>`
              )
              .join("")
          : `<p class="muted">库存为空或暂无可估算的数据。</p>`
      }
      <p class="muted" style="font-size:11px;margin-top:8px">碳排 = 重量 × 生产系数 + 浪费量 × 浪费系数，系数取自公开排放数据集。</p>
    </div>
  `;

  renderBarChart(container.querySelector("#nut-cal-chart"), {
    data: calData,
    max: Math.max(1200, ...calData.map((d) => d.value))
  });
}
'@

Write-File "src/modules/purchase/index.js" @'
// 采购页已合并进库存页（#/inventory），此处保留路由做重定向，避免旧链接断链
export function renderPurchase() {
  if (location.hash !== "#/inventory") {
    location.hash = "#/inventory";
  }
}
'@

Write-File "src/modules/settings/index.js" @'
// 我的 / 设置页：账号信息 + 同步说明 + 其他设置
import { authService } from "../../services/authService.js";
import { hasGuestData, hydrate, clearGuestData } from "../../store/persistence.js";

const esc = (v) =>
  String(v == null ? "" : v).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

// 按 id 去重合并两个列表（导入本机数据时用）
function mergeList(a, b) {
  const map = new Map();
  [...(a || []), ...(b || [])].forEach((item) => {
    if (item && item.id) map.set(item.id, item);
  });
  return [...map.values()];
}

function accountCard(user) {
  if (!user) {
    return `
      <div class="card account-card">
        <div class="account-row">
          <span class="account-av guest">游</span>
          <div class="account-info">
            <div class="account-name">游客模式</div>
            <div class="muted">数据只保存在这台设备，清理浏览器数据会丢失</div>
          </div>
        </div>
        <div class="account-ops">
          <button id="acc-login">登录 / 注册</button>
        </div>
      </div>`;
  }
  const joined = user.createdAt ? new Date(user.createdAt).toLocaleDateString("zh-CN") : "";
  return `
    <div class="card account-card">
      <div class="account-row">
        <span class="account-av">${esc((user.username || "我").slice(0, 1).toUpperCase())}</span>
        <div class="account-info">
          <div class="account-name">${esc(user.username)}</div>
          <div class="muted">已开启云端同步${joined ? " · 注册于 " + joined : ""}</div>
        </div>
      </div>
      <div class="account-ops">
        <button id="acc-logout" class="btn-ghost">退出登录</button>
        ${hasGuestData() ? '<button id="acc-import">导入本机游客数据</button>' : ""}
        <button id="acc-delete" class="btn-danger">注销账号</button>
      </div>
    </div>`;
}

export function renderSettings(container, state, store) {
  const settings = state.settings || {};
  const user = state.user;

  container.innerHTML = `
    ${accountCard(user)}
    <div class="card">
      <h3>我的设置</h3>
      <p class="muted">AI 荐菜能力由服务端代理内置，API Key 仅存于服务端，不会暴露给前端，无需在此填写。</p>
      <p class="muted" style="font-size:12px">若图片识别不可用，请联系管理员在项目根目录 <code>.env</code> 中配置 <code>GLM_API_KEY</code>。</p>
    </div>
    <div class="card">
      <h3>其他设置</h3>
      <label style="display:block;margin:8px 0 4px;font-size:13px">临期提醒阈值（天）</label>
      <input type="number" id="set-expiry" value="${settings.expiryThresholdDays ?? 3}" min="1" max="30" style="width:80px;padding:6px" />
      <div style="margin-top:10px">
        <button id="set-save">保存</button>
        <span id="set-tip" class="muted" style="margin-left:8px"></span>
      </div>
    </div>`;

  const tip = container.querySelector("#set-tip");
  container.querySelector("#set-save").onclick = () => {
    const expiry = parseInt(container.querySelector("#set-expiry").value, 10) || 3;
    store.dispatch({ type: "SETTINGS_UPDATE", payload: { expiryThresholdDays: expiry } });
    tip.textContent = "已保存 ✓";
    setTimeout(() => (tip.textContent = ""), 2000);
  };

  const loginBtn = container.querySelector("#acc-login");
  if (loginBtn) loginBtn.onclick = () => (location.hash = "#/login");

  const logoutBtn = container.querySelector("#acc-logout");
  if (logoutBtn) {
    logoutBtn.onclick = async () => {
      if (!window.confirm("退出后本机数据会保留，云端数据仍在账号中。确定退出？")) return;
      await authService.logout();
      location.hash = "#/login";
      location.reload();
    };
  }

  const importBtn = container.querySelector("#acc-import");
  if (importBtn) {
    importBtn.onclick = () => {
      if (!window.confirm("把本机游客数据合并到当前账号？合并后本机游客数据会清空。")) return;
      const guest = hydrate(null);
      const cur = store.getState();
      store.dispatch({
        type: "USER_LOGIN",
        payload: {
          user,
          state: {
            ...cur,
            inventory: mergeList(cur.inventory, guest.inventory),
            diary: mergeList(cur.diary, guest.diary),
            recipes: mergeList(cur.recipes, guest.recipes),
            nutritionLog: mergeList(cur.nutritionLog, guest.nutritionLog)
          }
        }
      });
      clearGuestData();
      alert("已导入，正在同步到云端。");
      location.reload();
    };
  }

  const deleteBtn = container.querySelector("#acc-delete");
  if (deleteBtn) {
    deleteBtn.onclick = async () => {
      if (!window.confirm("注销账号会永久删除该账号及其全部云端数据，且无法恢复。确定继续？")) return;
      if (!window.confirm("最后确认：真的要注销「" + user.username + "」吗？")) return;
      try {
        await authService.deleteAccount();
        location.hash = "#/login";
        location.reload();
      } catch (e) {
        alert("注销失败：" + e.message);
      }
    };
  }
}
'@

Write-File "src/modules/resale/index.js" @'
export function renderResale(container) {
  container.innerHTML = `<div class="card"><h3>一键转手</h3><p class="muted">临期食材一键生成转卖文案，转让至校园拼单群</p></div>`;
}
'@

Write-Host ""
Write-Host "==> 脚手架文件生成完毕" -ForegroundColor Cyan

# ───────────────────────────── 安装依赖 ─────────────────────────────
if ($SkipInstall) {
  Write-Host "    已跳过 npm install（-SkipInstall）" -ForegroundColor Yellow
  Write-Host "    请手动运行: npm.cmd install" -ForegroundColor Yellow
  exit 0
}

$npm = (Get-Command npm.cmd -ErrorAction SilentlyContinue)
if (-not $npm) {
  Write-Host "    [警告] 未找到 npm.cmd，请先安装 Node.js 并确保在 PATH 中" -ForegroundColor Yellow
  Write-Host "    安装完成后手动运行: npm.cmd install" -ForegroundColor Yellow
  exit 0
}

Write-Host "==> 安装依赖 (npm install)..." -ForegroundColor Cyan
& $npm.Source install
if ($LASTEXITCODE -ne 0) {
  Write-Host "    [错误] npm install 失败，请检查网络或 npm 配置" -ForegroundColor Red
  exit $LASTEXITCODE
}

Write-Host ""
Write-Host "==> 初始化完成！" -ForegroundColor Green
Write-Host "    配置 Key : 复制 .env.example 为 .env，填入 GLM_API_KEY" -ForegroundColor Green
Write-Host "    启动后端: npm.cmd run server   （端口 3001，注入 API Key）" -ForegroundColor Green
Write-Host "    启动开发: npm.cmd run dev      （端口 5173，代理 /api 到后端）" -ForegroundColor Green
Write-Host "    生产构建: npm.cmd run build" -ForegroundColor Green
Write-Host "    文档入口: wiki\00-首页.md" -ForegroundColor Green
