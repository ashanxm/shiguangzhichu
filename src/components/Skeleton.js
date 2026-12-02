// 加载占位：结构与真实卡片接近，避免加载完成时布局跳动
// hint 使用产品自己的语气，不写通用填充文案
export function skeletonCards(count = 2, hint = "") {
  const card = `
    <div class="card sk-card-wrap">
      <div class="sk sk-line sk-title w45"></div>
      <div class="sk sk-line w75"></div>
      <div class="sk sk-line"></div>
      <div class="sk sk-line w60"></div>
    </div>`;
  const head = hint
    ? `<p class="loading-hint">${hint}<span class="loading-dots"><i></i><i></i><i></i></span></p>`
    : "";
  return head + card.repeat(Math.max(1, count));
}

// 列表型占位（库存识别结果等）
export function skeletonLines(count = 3, hint = "") {
  const line = `
    <div class="sk-card-wrap" style="display:flex;gap:10px;align-items:center;padding:8px 0">
      <div class="sk" style="width:34px;height:34px;border-radius:10px"></div>
      <div style="flex:1"><div class="sk sk-line w60" style="margin:2px 0 6px"></div><div class="sk sk-line w30" style="margin:0"></div></div>
    </div>`;
  const head = hint
    ? `<p class="loading-hint">${hint}<span class="loading-dots"><i></i><i></i><i></i></span></p>`
    : "";
  return head + line.repeat(Math.max(1, count));
}