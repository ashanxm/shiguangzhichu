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