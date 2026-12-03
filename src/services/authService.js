// 账号接口封装：token 存在 localStorage，请求带 Authorization: Bearer <token>
// 后端：server/index.js + server/auth.js（数据存 PostgreSQL）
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