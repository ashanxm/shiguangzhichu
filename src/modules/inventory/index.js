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
