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
