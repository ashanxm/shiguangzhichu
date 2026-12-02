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
