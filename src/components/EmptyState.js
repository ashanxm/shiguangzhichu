export function renderEmpty(el, { text = "暂无数据", sub = "", icon = "📭" } = {}) {
  el.innerHTML = `<div class="empty"><span class="ic">${icon}</span><div class="t">${text}</div>${sub ? `<div class="s">${sub}</div>` : ""}</div>`;
}
