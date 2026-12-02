import { last7Days, formatDate } from "../../utils/date.js";
import { renderBarChart } from "../../components/BarChart.js";

export function renderDiary(container, state) {
  container.innerHTML = `<div class="card"><h3>近 7 天开火次数</h3><div id="week-bar"></div></div>
    <div class="card"><h3>最近记录</h3>${state.diary.slice(-5).reverse().map((d) => `<div>${formatDate(d.date)} ${d.mealType} · ${d.recipeName || "—"}</div>`).join("") || "<p class='muted'>还没有记录</p>"}</div>`;
  const days = last7Days();
  const counts = days.map((d) => ({ label: d.slice(5), value: state.diary.filter((x) => x.date === d).length }));
  renderBarChart(container.querySelector("#week-bar"), { data: counts });
}