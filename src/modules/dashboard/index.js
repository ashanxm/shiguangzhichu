import { renderStackedBar } from "../../components/StackedBar.js";
import { renderBarChart } from "../../components/BarChart.js";
import { daysLeft, last7Days, formatDate } from "../../utils/date.js";

export function renderDashboard(container, state) {
  const inv = state.inventory || [];
  const diary = state.diary || [];
  const threshold = state.settings?.expiryThresholdDays ?? 3;

  // —— 核心指标（区分有效 vs 已过期；常备调料不计入）——
  const activeItems = inv.filter((i) => !i.isExpired && !i.isPantry);
  const expiredItems = inv.filter((i) => !i.isPantry && (i.isExpired || daysLeft(i.expiryDate) < 0));
  const expiringItems = activeItems.filter((i) => {
    const d = daysLeft(i.expiryDate);
    return d >= 0 && d <= threshold;
  });
  const used = inv.reduce((s, i) => s + (i.usedAmount || 0), 0);
  const wasted = inv.reduce((s, i) => s + (i.wastedAmount || 0), 0);

  // —— 近 7 天开火（与日记联动）——
  const days = last7Days();
  const weekFireData = days.map((d) => ({
    label: d.slice(5),
    value: diary.filter((x) => x.date === d).length
  }));

  // —— 分类分布（与库存联动；归一化历史英文分类 + 固定顺序）——
  const CAT_ORDER = ["蔬菜", "肉蛋", "水果", "主食", "调料", "其他"];
  const CAT_ALIAS = { veg: "蔬菜", vegetable: "蔬菜", meat: "肉蛋", egg: "肉蛋", fruit: "水果", staple: "主食", seasoning: "调料", condiment: "调料", other: "其他" };
  const catCount = new Map();
  activeItems.forEach((i) => {
    const raw = i.category || "其他";
    const c = CAT_ALIAS[raw] || raw;
    catCount.set(c, (catCount.get(c) || 0) + 1);
  });
  const catData = [...catCount.entries()]
    .sort((a, b) => {
      const ia = CAT_ORDER.indexOf(a[0]);
      const ib = CAT_ORDER.indexOf(b[0]);
      return (ia < 0 ? 99 : ia) - (ib < 0 ? 99 : ib);
    })
    .map(([label, value]) => ({ label, value }));

  // —— 今日 / 临期明细 ——
  const todayStr = formatDate(new Date());
  const itemsDueToday = activeItems.filter((i) => i.expiryDate === todayStr);
  const expiringHtml = expiringItems.length
    ? expiringItems
        .map((i) => {
          const d = daysLeft(i.expiryDate);
          const warnCls = i.expiryDate === todayStr ? "danger" : "warn";
          return `<div class="inv-item"><div class="inv-info"><div class="name">${i.name}</div><div class="meta">× ${i.quantity}${i.unit || ""} · ${i.category || ""}</div></div><span class="tag ${warnCls}">剩 ${d} 天${i.expiryDate === todayStr ? " · 今天到期" : ""}</span></div>`;
        })
        .join("")
    : `<p class="muted">没有即将临期的食材 🎉</p>`;

  // —— 日记最近 5 条 ——
  const recentDiary = [...diary].reverse().slice(0, 5);
  const diaryHtml = recentDiary.length
    ? recentDiary
        .map(
          (d) => `
          <div style="padding:8px 0;border-bottom:1px dashed var(--border-soft)">
            <b>${d.recipeName || "未命名"}</b>
            <span class="muted" style="margin-left:8px">${d.mealType || ""} · ${formatDate(d.date)}</span>
            ${d.calories ? `<span class="muted" style="margin-left:8px">${d.calories} kcal${d.protein ? " · 蛋白 " + d.protein + "g" : ""}</span>` : ""}
          </div>`
        )
        .join("")
    : `<p class="muted">还没有做过饭。去「今餐清单」点「开始制作」会自动记一笔～</p>`;

  container.innerHTML = `
    <div class="stat-grid">
      <div class="stat-card"><div class="num">${activeItems.length}</div><div class="lbl">有效食材</div></div>
      <div class="stat-card"><div class="num ${expiringItems.length ? "warn" : ""}">${expiringItems.length}</div><div class="lbl">即将临期</div></div>
      <div class="stat-card"><div class="num ${expiredItems.length ? "danger" : ""}">${expiredItems.length}</div><div class="lbl">已过期</div></div>
    </div>

    <div class="card">
      <h3><span class="ic">📈</span>近 7 天开火</h3>
      <p class="muted">合计 ${diary.length} 次 · 今天 ${weekFireData[weekFireData.length - 1].value} 次</p>
      <div id="week-fire-bar"></div>
    </div>

    <div class="card">
      <h3><span class="ic">🥗</span>分类分布</h3>
      ${
        catData.length
          ? `<div id="cat-bar" class="bar-chart"></div>`
          : `<p class="muted">库存为空，暂无分类数据</p>`
      }
    </div>

    <div class="card">
      <h3><span class="ic">⚠️</span>今日 / 临期明细</h3>
      <div>${expiringHtml}</div>
    </div>

    <div class="card">
      <h3><span class="ic">📝</span>最近饮食日记</h3>
      <div>${diaryHtml}</div>
    </div>

    <div class="card">
      <h3><span class="ic">📉</span>用量率看板</h3>
      <p class="muted">已用 ${used} · 浪费 ${wasted}</p>
      <div id="stacked"></div>
    </div>
  `;

  renderBarChart(container.querySelector("#week-fire-bar"), { data: weekFireData });
  if (catData.length) renderBarChart(container.querySelector("#cat-bar"), { data: catData });
  renderStackedBar(container.querySelector("#stacked"), { used, wasted });
}
