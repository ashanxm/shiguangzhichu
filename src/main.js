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