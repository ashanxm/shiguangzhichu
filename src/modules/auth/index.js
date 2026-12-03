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
          <details id="auth-db-field" style="margin-top:12px;text-align:left" ${authService.hasDb() ? "" : "open"}>
            <summary class="muted" style="font-size:12px;cursor:pointer">数据库连接设置</summary>
            <input id="auth-dburl" type="password" autocomplete="off" spellcheck="false"
              placeholder="postgresql://user:pass@xxx.neon.tech/neondb?sslmode=require"
              value="${authService.getDbUrl().replace(/"/g, "&quot;")}"
              style="width:100%;margin-top:8px;padding:8px;font-size:12px" />
            <p class="muted" style="font-size:11px;margin:6px 0 0">只保存在这台设备，不会写入代码或上传。</p>
          </details>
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
  const dbInput = container.querySelector("#auth-dburl");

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
    const dbUrl = dbInput.value.trim();
    if (dbUrl) authService.setDbUrl(dbUrl);
    if (!authService.hasDb()) {
      showError("请先在下方「数据库连接设置」里填写数据库连接串");
      setBusy(false);
      return;
    }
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