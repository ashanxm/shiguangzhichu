import { computeGaps } from "../../services/purchaseService.js";
import { expandSteps } from "../../services/glmService.js";
import { formatDate, inferMealType } from "../../utils/date.js";
import { priceInfo } from "../../data/foodPrices.js";

const DIFFICULTY_LABEL = { easy: "简单", medium: "中等", hard: "较难" };

export function renderMealplan(container, state, store) {
  const recipe = state.ui?.selectedRecipe;

  // 空状态：尚未接受推荐
  if (!recipe) {
    container.innerHTML = `
      <div class="card">
        <div class="empty">
          <span class="ic">📋</span>
          <div class="t">还没有今餐清单</div>
          <div class="s">去荐菜页上传照片，选一道菜并点「接受推荐」</div>
          <a href="#/" class="btn" style="display:inline-block;margin-top:14px">去荐菜</a>
        </div>
      </div>`;
    return;
  }

  const inventory = state.inventory || [];
  const ingredients = recipe.ingredients || [];
  const gaps = computeGaps(ingredients, inventory);
  const totalGapCost = gaps.reduce((sum, g) => sum + (g.estPrice || 0), 0);

  // 食材用量：逐项比对当前库存，标注「充足 / 缺口」
  const ingredientRows = ingredients.length
    ? ingredients
        .map((ing) => {
          const have = inventory.filter((i) => i.name === ing.name).reduce((s, i) => s + (i.quantity || 0), 0);
          const need = Number(ing.amount) || 0;
          const enough = have >= need;
          const shortage = Math.max(0, need - have);
          const statusTag = enough
            ? `<span class="tag">库存充足</span>`
            : `<span class="tag warn">缺 ${shortage}${ing.unit || ""}</span>`;
          return `
            <div class="mp-row">
              <span class="mp-name">${ing.name}</span>
              <span class="mp-amt">${need} ${ing.unit || ""}</span>
              ${statusTag}
            </div>`;
        })
        .join("")
    : `<p class="muted">AI 未返回这道菜的食材明细</p>`;

  // 制作步骤：简洁（AI 原始 3 步）/ 详细（按需展开）两种视图
  const briefSteps = (recipe.steps || []).length
    ? recipe.steps
    : ["AI 未返回这道菜的制作步骤"];

  // 采购缺口清单（价格悬浮可看各买菜渠道报价）
  const gapRows = gaps.length
    ? gaps
        .map((g) => {
          const p = priceInfo(g.name);
          const tip = p.matched
            ? `${p.sources.map((s) => `${s.source} ¥${s.price}`).join(" · ")}（每${p.unit}）`
            : "未收录该食材，按参考均价估算";
          return `
          <div class="mp-row">
            <span class="mp-name">${g.name}</span>
            <span class="mp-amt">需 ${g.needAmount}${g.unit || ""} · 已有 ${g.haveAmount}${g.unit || ""}</span>
            <span class="tag warn">缺 ${g.gapAmount}${g.unit || ""}</span>
            <span class="mp-price" title="${tip}">≈ ¥${(g.estPrice || 0).toFixed(1)}</span>
            <a class="mp-buy" href="https://s.taobao.com/search?q=${encodeURIComponent(g.name)}" target="_blank" rel="noopener" title="去淘宝搜索比价">搜</a>
          </div>`;
        })
        .join("")
    : `<div class="empty"><span class="ic">✅</span><div class="t">库存齐全</div><div class="s">这道菜所需食材都在冰箱里，无需采购</div></div>`;

  const gapTotal = gaps.length
    ? `<div class="mp-total">预计采购金额 ≈ <b>¥${totalGapCost.toFixed(1)}</b></div>
       <div class="muted" style="font-size:12px;margin-top:6px">参考公开均价（非实时），悬浮查看渠道报价</div>`
    : "";

  container.innerHTML = `
    <div class="card">
      <h3><span class="ic">📋</span>今餐清单</h3>
      <div class="mp-head">
        <b class="mp-title">${recipe.name}</b>
        <div class="muted">${recipe.cookTime} 分钟 · ${DIFFICULTY_LABEL[recipe.difficulty] || recipe.difficulty} · ${recipe.calories} kcal · 蛋白 ${recipe.protein}g</div>
        <div style="margin-top:6px">${(recipe.tags || []).map((t) => `<span class="tag">${t}</span>`).join("")}</div>
      </div>
    </div>

    <div class="card">
      <h3><span class="ic">🥬</span>食材用量</h3>
      <div class="mp-list">${ingredientRows}</div>
    </div>

    <div class="card">
      <div class="mp-step-head">
        <h3><span class="ic">👨‍🍳</span>制作步骤</h3>
        <div class="mp-seg" id="mp-step-seg" role="tablist" aria-label="步骤详略切换">
          <button type="button" data-mode="brief" role="tab" aria-selected="true">简洁</button>
          <button type="button" data-mode="detail" role="tab" aria-selected="false">详细</button>
        </div>
      </div>
      <ol class="mp-steps" id="mp-steps">${briefSteps.map((s) => `<li>${s}</li>`).join("")}</ol>
      <p class="muted" id="mp-step-tip" style="font-size:12px;margin:6px 0 0" hidden></p>
    </div>

    <div class="card">
      <h3><span class="ic">🛒</span>采购缺口清单</h3>
      <div class="mp-list">${gapRows}</div>
      ${gapTotal}
      <div class="mp-actions">
        ${gaps.length ? `<button id="mp-copy" class="btn-block" style="margin-top:8px">复制采购清单</button>
        <button id="mp-inbound" class="btn-block" style="margin-top:8px">一键补齐</button>` : ""}
        <button id="mp-consume" class="btn-block" style="margin-top:8px">开始制作</button>
        <a href="#/" class="btn-block mp-back">返回荐菜</a>
      </div>
    </div>
  `;

  // 复制采购清单：多多买菜/美团等没有开放接口，复制后到 App 搜索框粘贴最省事
  const copyBtn = container.querySelector("#mp-copy");
  if (copyBtn) {
    copyBtn.onclick = async () => {
      const text = gaps.map((g) => `${g.name} ${g.gapAmount}${g.unit || ""}`).join("\n");
      let done = false;
      try {
        await navigator.clipboard.writeText(text);
        done = true;
      } catch (e) {
        // http 页面没有剪贴板权限，退回到 textarea 选中复制
        const ta = document.createElement("textarea");
        ta.value = text;
        ta.style.position = "fixed";
        ta.style.opacity = "0";
        document.body.appendChild(ta);
        ta.select();
        try {
          done = document.execCommand("copy");
        } catch (e2) {
          done = false;
        }
        ta.remove();
      }
      copyBtn.textContent = done ? "✅ 已复制，去 App 粘贴" : "复制失败，请手动选择";
      setTimeout(() => (copyBtn.textContent = "复制采购清单"), 2500);
    };
  }

  // 一键补齐缺口：把缺失食材入库（复用 INVENTORY_INBOUND），随后重渲染刷新缺口
  const inboundBtn = container.querySelector("#mp-inbound");
  if (inboundBtn) {
    inboundBtn.onclick = () => {
      store.dispatch({ type: "INVENTORY_INBOUND", payload: gaps });
      renderMealplan(container, store.getState(), store);
    };
  }

  // 开始制作：按食材名 FEFO 扣减库存（复用 INVENTORY_CONSUME），同时写日记（DIARY_ADD）
  const consumeBtn = container.querySelector("#mp-consume");
  if (consumeBtn) {
    consumeBtn.onclick = () => {
      store.dispatch({
        type: "INVENTORY_CONSUME",
        payload: ingredients.map((i) => ({ name: i.name, amount: Number(i.amount) || 0 }))
      });
      store.dispatch({
        type: "DIARY_ADD",
        payload: {
          date: formatDate(new Date()),
          mealType: inferMealType(),
          recipeName: recipe.name,
          recipeId: recipe.id,
          calories: recipe.calories,
          protein: recipe.protein,
          ingredients: ingredients.map((i) => i.name).join("、")
        }
      });
      renderMealplan(container, store.getState(), store);
      const btn = container.querySelector("#mp-consume");
      if (btn) {
        btn.textContent = "✅ 已记录";
        btn.disabled = true;
      }
    };
  }

  // ===== 步骤详略切换：简洁（默认） / 详细（按需让 AI 展开，结果本地缓存）=====
  const seg = container.querySelector("#mp-step-seg");
  const stepsEl = container.querySelector("#mp-steps");
  const tipEl = container.querySelector("#mp-step-tip");
  const MODE_KEY = "sgzc:stepsMode";
  const cacheKey = (id) => "sgzc:detail:" + id;

  const readCache = () => {
    try {
      const raw = localStorage.getItem(cacheKey(recipe.id));
      const arr = raw ? JSON.parse(raw) : null;
      return Array.isArray(arr) && arr.length ? arr : null;
    } catch (e) {
      return null;
    }
  };
  const writeCache = (steps) => {
    try {
      localStorage.setItem(cacheKey(recipe.id), JSON.stringify(steps));
    } catch (e) {
      /* 隐私模式下忽略 */
    }
  };
  const paint = (list, tip) => {
    stepsEl.innerHTML = list.map((s) => `<li>${s}</li>`).join("");
    tipEl.hidden = !tip;
    tipEl.textContent = tip || "";
  };
  const markActive = (mode) => {
    seg.querySelectorAll("button").forEach((b) => {
      const on = b.dataset.mode === mode;
      b.classList.toggle("active", on);
      b.setAttribute("aria-selected", on ? "true" : "false");
    });
  };

  const applyMode = async (mode) => {
    try {
      localStorage.setItem(MODE_KEY, mode);
    } catch (e) {
      /* 隐私模式下忽略 */
    }
    markActive(mode);
    if (mode === "brief") {
      paint(briefSteps, "");
      return;
    }
    const cached = readCache();
    if (cached) {
      paint(cached, "已展开为详细步骤");
      return;
    }
    paint([], "正在生成详细步骤…");
    seg.querySelectorAll("button").forEach((b) => (b.disabled = true));
    const r = await expandSteps(recipe);
    seg.querySelectorAll("button").forEach((b) => (b.disabled = false));
    if (r && r.ok && r.steps.length) {
      writeCache(r.steps);
      paint(r.steps, "已展开为详细步骤");
    } else {
      paint(briefSteps, "详细步骤生成失败：" + ((r && r.error && r.error.message) || "请稍后重试"));
      markActive("brief");
    }
  };

  let initMode = "brief";
  try {
    initMode = localStorage.getItem(MODE_KEY) === "detail" ? "detail" : "brief";
  } catch (e) {
    initMode = "brief";
  }
  seg.querySelectorAll("button").forEach((b) => {
    b.onclick = () => applyMode(b.dataset.mode);
  });
  applyMode(initMode);
}
