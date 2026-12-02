// 采购页已合并进库存页（#/inventory），此处保留路由做重定向，避免旧链接断链
export function renderPurchase() {
  if (location.hash !== "#/inventory") {
    location.hash = "#/inventory";
  }
}
