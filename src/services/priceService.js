import { priceInfo } from "../data/foodPrices.js";

// 按数量 + 单位估算花费：g / ml 先换算成斤，其余按表内单位直接相乘
// 单价取多平台（叮咚买菜 / 盒马鲜生 / 美团买菜 / 菜市场）参考价的均值
export function costOf(name, amount, unit) {
  const info = priceInfo(name);
  let qty = Number(amount) || 0;
  const u = String(unit || "").trim();
  if (/^(g|克|ml|毫升)$/i.test(u)) qty = qty / 500;
  return Math.round(info.avg * qty * 10) / 10;
}
