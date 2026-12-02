import { renderBarChart } from "../../components/BarChart.js";
import { computeCarbon } from "../../services/nutritionService.js";
import { formatDate, last7Days } from "../../utils/date.js";

const MEAL_LABEL = {
  breakfast: "早餐",
  lunch: "午餐",
  dinner: "晚餐",
  snack: "加餐"
};

// 估算一条库存的重量（kg）：优先用「估算重/体积」，否则按单位换算
function estimateKg(item) {
  const q = Number(item.quantity) || 0;
  if (q <= 0) return 0;
  const av = Number(item.approxValue) || 0;
  const au = item.approxUnit;
  if (av > 0 && au === "g") return (q * av) / 1000;
  if (av > 0 && au === "ml") return (q * av) / 1000;
  if (av > 0 && au === "count") return q * av * 0.1;
  const u = String(item.unit || "").toLowerCase();
  if (u === "kg") return q;
  if (u === "斤") return q * 0.5;
  if (u === "两") return q * 0.05;
  if (u === "g" || u === "克") return q / 1000;
  if (["ml", "毫升", "l", "升"].includes(u)) return q / 1000;
  if (["个", "只", "根", "条", "粒", "片", "块", "count"].includes(u)) return q * 0.1;
  if (["袋", "盒", "瓶", "包"].includes(u)) return q * 0.25;
  return q * 0.1;
}

const ROW_STYLE =
  "display:flex;justify-content:space-between;align-items:center;gap:10px;padding:8px 0;border-bottom:1px dashed rgba(0,0,0,0.08);font-size:13px";

export function renderNutrition(container, state) {
  const diary = state.diary || [];
  const inv = (state.inventory || []).filter((i) => !i.isPantry);
  const today = formatDate(new Date());

  // —— 今日营养（来自日记）——
  const todayMeals = diary.filter((d) => d.date === today);
  const calories = Math.round(todayMeals.reduce((s, d) => s + (Number(d.calories) || 0), 0));
  const protein = Math.round(todayMeals.reduce((s, d) => s + (Number(d.protein) || 0), 0));

  // —— 近 7 天热量趋势（来自日记）——
  const days = last7Days();
  const calData = days.map((d) => ({
    label: d.slice(5),
    value: Math.round(diary.filter((x) => x.date === d).reduce((s, x) => s + (Number(x.calories) || 0), 0))
  }));

  // —— 库存碳足迹（来自库存）——
  const rows = inv
    .map((i) => {
      const kg = estimateKg(i);
      const wastedKg = estimateKg({ ...i, quantity: Number(i.wastedAmount) || 0 });
      const { carbon, factors } = computeCarbon(i.name, kg, wastedKg);
      return { name: i.name, kg, carbon, source: factors.source };
    })
    .filter((r) => r.carbon > 0)
    .sort((a, b) => b.carbon - a.carbon);
  const topCarbon = rows.slice(0, 5);
  const totalCarbon = rows.reduce((s, r) => s + r.carbon, 0);

  // —— 最近饮食明细（来自日记）——
  const recent = [...diary]
    .sort((a, b) => (b.createdAt || 0) - (a.createdAt || 0))
    .slice(0, 8);

  container.innerHTML = `
    <div class="card">
      <h3>营养 / 碳足迹账本</h3>
      <p class="muted" style="margin:2px 0 0;font-size:12px">数据实时来自「饮食日记」与「库存」，无需手动录入。</p>
    </div>
    <div class="stat-grid">
      <div class="stat-card"><div class="num">${calories}</div><div class="lbl">今日热量 kcal</div></div>
      <div class="stat-card"><div class="num">${protein}</div><div class="lbl">今日蛋白质 g</div></div>
      <div class="stat-card"><div class="num">${todayMeals.length}</div><div class="lbl">今日开火次数</div></div>
      <div class="stat-card"><div class="num">${totalCarbon.toFixed(1)}</div><div class="lbl">库存碳足迹 kg CO₂e</div></div>
    </div>
    <div class="card">
      <h3>近 7 天热量</h3>
      <div id="nut-cal-chart"></div>
      ${calData.every((d) => !d.value) ? `<p class="muted" style="font-size:12px">还没有饮食记录：去今餐清单点「开始制作」，或在荐菜页接受推荐。</p>` : ""}
    </div>
    <div class="card">
      <h3>最近饮食明细</h3>
      ${
        recent.length
          ? recent
              .map(
                (d) => `<div style="${ROW_STYLE}">
                  <span class="muted" style="flex:0 0 96px">${d.date.slice(5)} · ${MEAL_LABEL[d.mealType] || d.mealType || "用餐"}</span>
                  <b style="flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${d.recipeName || "未命名"}</b>
                  <span class="muted">${Math.round(d.calories || 0)} kcal · 蛋白 ${Math.round(d.protein || 0)}g</span>
                </div>`
              )
              .join("")
          : `<p class="muted">暂无记录。在「今餐清单」点开始制作后，这里会自动出现。</p>`
      }
    </div>
    <div class="card">
      <h3>库存碳足迹 Top 5</h3>
      ${
        topCarbon.length
          ? topCarbon
              .map(
                (r) => `<div style="${ROW_STYLE}">
                  <b style="flex:1">${r.name}</b>
                  <span class="muted">约 ${r.kg.toFixed(2)} kg</span>
                  <span style="color:var(--brand);font-weight:600">${r.carbon.toFixed(2)} kg CO₂e</span>
                  <span class="tag" title="系数来源：${r.source}">${r.source}</span>
                </div>`
              )
              .join("")
          : `<p class="muted">库存为空或暂无可估算的数据。</p>`
      }
      <p class="muted" style="font-size:11px;margin-top:8px">碳排 = 重量 × 生产系数 + 浪费量 × 浪费系数，系数取自公开排放数据集。</p>
    </div>
  `;

  renderBarChart(container.querySelector("#nut-cal-chart"), {
    data: calData,
    max: Math.max(1200, ...calData.map((d) => d.value))
  });
}
