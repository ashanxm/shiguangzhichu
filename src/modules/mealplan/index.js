import { computeGaps } from "../../services/purchaseService.js";
import { formatDate, inferMealType } from "../../utils/date.js";
import { PRICE_SOURCES, priceInfo } from "../../data/foodPrices.js";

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

  // 制作步骤
  const stepsHtml = (recipe.steps || []).length
    ? recipe.steps.map((s, i) => `<li>${s}</li>`).join("")
    : `<li class="muted">AI 未返回这道菜的制作步骤</li>`;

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
          </div>`;
        })
        .join("")
    : `<div class="empty"><span class="ic">✅</span><div class="t">库存齐全</div><div class="s">这道菜所需食材都在冰箱里，无需采购</div></div>`;

  const gapTotal = gaps.length
    ? `<div class="mp-total">预计采购金额 ≈ <b>¥${totalGapCost.toFixed(1)}</b></div>
       <div class="muted" style="font-size:12px;margin-top:6px">参考 ${PRICE_SOURCES.join(" / ")} 公开价（非实时），悬浮单行价格可看各渠道报价</div>`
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
      <h3><span class="ic">👨‍🍳</span>制作步骤</h3>
      <ol class="mp-steps">${stepsHtml}</ol>
    </div>

    <div class="card">
      <h3><span class="ic">🛒</span>采购缺口清单</h3>
      <div class="mp-list">${gapRows}</div>
      ${gapTotal}
      <div class="mp-actions">
        ${gaps.length ? `<button id="mp-inbound" class="btn-block">一键补齐缺口（入库）</button>` : ""}
        <button id="mp-consume" class="btn-block" style="margin-top:8px">开始制作（扣减库存）</button>
        <a href="#/" class="btn-block mp-back">返回荐菜</a>
      </div>
    </div>
  `;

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
        btn.textContent = "✅ 已开始制作，库存已扣减 · 日记已记录";
        btn.disabled = true;
      }
    };
  }
}
