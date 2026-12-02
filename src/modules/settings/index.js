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