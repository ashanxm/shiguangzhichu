export function renderBarChart(el, { data = [], max }) {
  const m = max || Math.max(1, ...data.map((d) => d.value || 0));
  el.innerHTML = `<div class="bar-chart">${data
    .map(
      (d) =>
        `<div class="bar-col"><div class="bar-wrap"><div class="bar" style="height:${Math.max(2, ((d.value || 0) / m) * 100)}%"><span>${d.value || 0}</span></div></div>${d.label ? `<div class="bar-label" title="${d.label}">${d.label}</div>` : ""}</div>`
    )
    .join("")}</div>`;
}
