export function renderStackedBar(el, { used = 0, wasted = 0 }) {
  const total = used + wasted || 1;
  el.innerHTML = `<div class="stacked"><div class="used" style="width:${(used / total) * 100}%"></div><div class="wasted" style="width:${(wasted / total) * 100}%"></div></div>`;
}