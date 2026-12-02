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