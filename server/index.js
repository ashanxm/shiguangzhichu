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
        res.writeHead(200, { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-cache" });
        res.end(html);
      });
      return;
    }
    const ext = path.extname(filePath).toLowerCase();
    // index.html 不缓存（保证每次拿到最新构建），带哈希的静态资源可长期缓存
    const cache = ext === ".html" ? "no-cache" : urlPath.startsWith("/assets/") ? "public, max-age=31536000, immutable" : "no-cache";
    res.writeHead(200, { "Content-Type": MIME[ext] || "application/octet-stream", "Cache-Control": cache });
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
