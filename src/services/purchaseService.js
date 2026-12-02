import { costOf } from "./priceService.js";
import { isBasicSeasoning } from "../utils/seasoning.js";

// 单位同义词归一化 → { value(数), unit: 'g' | 'ml' | 'count' | null }
// null 表示无法换算（完全陌生的单位）
function normalizeToBase(value, unit) {
  if (!Number.isFinite(value) || value <= 0) return null;
  const u = (unit || "").trim().toLowerCase();
  // 体积类 → 近似换算（液体密度 ≈ 1g/ml）
  if (["ml", "毫升", "milliliter", "milliliters"].includes(u)) return { value, unit: "ml" };
  if (["l", "升", "liter", "liters"].includes(u)) return { value: value * 1000, unit: "ml" };
  if (["m³", "立方米"].includes(u)) return { value: value * 1_000_000, unit: "ml" };
  // 重量类 → g
  if (["g", "克", "gm", "gram", "grams"].includes(u)) return { value, unit: "g" };
  if (["kg", "千克", "公斤"].includes(u)) return { value: value * 1000, unit: "g" };
  if (["斤", "市斤"].includes(u)) return { value: value * 500, unit: "g" };
  if (["两"].includes(u)) return { value: value * 50, unit: "g" };
  if (["盎司", "oz"].includes(u)) return { value: value * 28.35, unit: "g" };
  if (["磅", "lb", "lbs"].includes(u)) return { value: value * 453.59, unit: "g" };
  // 计数类
  if (["count", "个", "只", "根", "条", "粒", "片", "块", "瓶", "袋", "盒", "包", "罐", "听"].includes(u))
    return { value, unit: "count" };
  // 空单位或未知 → null（无法换算）
  return null;
}

// 计算库存缺口：优先用 approxValue 统一到同一基准做差
export function computeGaps(needed, inventory) {
  // 按 name 聚合库存（同名食材可能有多条，如分别在不同位置）
  const invByName = new Map();
  for (const item of inventory) {
    if (!item.name) continue;
    const arr = invByName.get(item.name) || [];
    arr.push(item);
    invByName.set(item.name, arr);
  }

  return needed
    // 基础调料属于厨房常备，不参与采购缺口（菜谱里的"盐适量/油少许"等）
    .filter((n) => !isBasicSeasoning(n.name))
    .map((n) => {
      const same = invByName.get(n.name) || [];
      const totalCount = same.reduce((s, i) => s + (i.quantity || 0), 0);

      // === 菜谱需求量换算到基准 ===
      const needBase = normalizeToBase(n.amount, n.unit);

      // === 库存持有量换算到基准 ===
      // 优先用 approxValue（每份估算重/体积），否则 fallback 到 item.unit 的数量换算
      let haveCountable = 0; // count 类直接累加数量
      let haveGrams = 0;    // g/ml 类累加换算值
      let haveUnknown = 0;  // 无法换算时的原始数量
      let haveBaseKind = null; // "g" | "ml" | "count" | null

      for (const item of same) {
        const qty = item.quantity || 0;
        let base = null;
        if (item.approxValue && item.approxUnit) {
          base = normalizeToBase(qty * item.approxValue, item.approxUnit);
        } else {
          base = normalizeToBase(qty, item.unit);
        }
        if (!base) {
          haveUnknown += qty;
          continue;
        }
        if (base.unit === "g" || base.unit === "ml") {
          haveGrams += base.value;
          haveBaseKind = base.unit; // g 和 ml 是两种不同基准，下面处理
        } else if (base.unit === "count") {
          haveCountable += base.value;
          haveBaseKind = "count";
        }
      }

      // === 缺口计算 ===
      let gapAmount, gapUnit, note = "";

      if (needBase) {
        // 菜谱有明确基准
        if (needBase.unit === "g" || needBase.unit === "ml") {
          // 菜谱要的是克/毫升
          if (haveBaseKind === needBase.unit) {
            // 库存也在同一基准（都 g 或都 ml）→ 直接比
            gapAmount = Math.max(0, needBase.value - haveGrams);
            gapUnit = needBase.unit;
          } else if (haveBaseKind === null && haveUnknown > 0) {
            // 库存完全没有 approx / 无法换算 → 只能按数量比（最粗的 fallback）
            gapAmount = Math.max(0, needBase.value - haveUnknown);
            gapUnit = n.unit;
            note = "（单位不可比，按数量估算）";
          } else {
            // 库存是 count 或另一基准 → 用菜谱名去 costOf 兜底（缺口数量直接用 amount）
            gapAmount = Math.max(0, n.amount - totalCount);
            gapUnit = n.unit;
          }
        } else if (needBase.unit === "count") {
          // 菜谱要的是计数
          if (haveBaseKind === "count" || haveUnknown > 0) {
            gapAmount = Math.max(0, needBase.value - (haveCountable + haveUnknown));
            gapUnit = n.unit;
          } else if (haveBaseKind === "g" || haveBaseKind === "ml") {
            // 库存是重量/体积、菜谱要计数 → 只能估算（保留 note）
            gapAmount = Math.max(0, needBase.value - totalCount);
            gapUnit = n.unit;
            note = "（按数量估算）";
          }
        }
      } else {
        // 菜谱也没有基准 → 直接原始数量比
        gapAmount = Math.max(0, (n.amount || 0) - totalCount);
        gapUnit = n.unit;
      }

      // gapAmount 太小（如 <0.1 克）跳过，避免无意义结果
      if (gapAmount < 0.1) return null;

      return {
        name: n.name,
        needAmount: n.amount,
        needUnit: n.unit,
        haveAmount: totalCount,
        haveGrams,
        gapAmount: Math.round(gapAmount * 10) / 10,
        gapUnit,
        estPrice: costOf(n.name, gapAmount, gapUnit),
        note
      };
    })
    .filter((g) => g !== null && g.gapAmount > 0);
}

export function buildPurchasePlan({ scene, budget, gaps, priceData = [] }) {
  const priority = { dorm: ["即食", "快手"], weekend: ["耐储", "主食"] };
  const items = gaps.map((g) => ({ ...g, price: g.estPrice, source: "建议采购" }));
  let total = items.reduce((s, i) => s + i.price, 0);
  while (total > budget && items.length) {
    items.pop();
    total = items.reduce((s, i) => s + i.price, 0);
  }
  return { totalCost: Number(total.toFixed(2)), withinBudget: total <= budget, items, suggestions: priority[scene] || [] };
}
