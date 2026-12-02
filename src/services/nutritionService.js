import foodComposition from "../data/foodComposition.json" assert { type: "json" };
import carbonFactors from "../data/carbonFactors.json" assert { type: "json" };

export function lookupFood(name) {
  return foodComposition.find((f) => f.name === name) || foodComposition.find((f) => name.includes(f.name) || f.name.includes(name));
}

export function computeCarbon(name, amountKg, wastedKg = 0) {
  const factor = carbonFactors.find((c) => c.name === name) || { productionFactor: 2, wasteFactor: 0.5, source: "默认系数" };
  const carbon = amountKg * factor.productionFactor + wastedKg * factor.wasteFactor;
  return { carbon: Number(carbon.toFixed(3)), factors: { source: factor.source, carbonFactor: factor.productionFactor, carbonFactorSource: "发布排放系数" } };
}

export function computeMeal(items) {
  const out = [];
  let total = { calories: 0, protein: 0, carbon: 0 };
  items.forEach(({ name, amount, unit }) => {
    const food = lookupFood(name);
    const gram = unit === "g" ? amount : (food ? amount * 100 : amount * 100);
    const calories = food ? Number(((food.caloriesPer100g * gram) / 100).toFixed(1)) : 0;
    const protein = food ? Number(((food.proteinPer100g * gram) / 100).toFixed(1)) : 0;
    const { carbon, factors } = computeCarbon(name, gram / 1000, 0);
    out.push({ name, amount, unit, calories, protein, carbon, factors: { ...factors, nutritionSource: food?.source || "未匹配成分表" } });
    total.calories += calories;
    total.protein += protein;
    total.carbon += carbon;
  });
  return { total, items: out };
}

export function carbonRank(nutritionLog, topN = 5) {
  return [...nutritionLog]
    .map((r) => ({ mealName: r.mealName || r.diaryId, carbon: r.total?.carbon || 0 }))
    .sort((a, b) => b.carbon - a.carbon)
    .slice(0, topN);
}