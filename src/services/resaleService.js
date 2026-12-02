import { fmtMoney } from "../utils/format.js";

export function suggestPrice(purchasePrice, daysLeft) {
  const rate = daysLeft <= 2 ? 0.5 : daysLeft <= 5 ? 0.7 : 0.9;
  return Number((purchasePrice * rate).toFixed(2));
}

export function generateCopy({ items, channel = "xianyu" }) {
  const lines = items.map((i) => `${i.amount}${i.unit} ${i.name}（${i.daysLeft} 天后到期）`);
  const total = items.reduce((s, i) => s + suggestPrice(i.purchasePrice || 0, i.daysLeft), 0);
  const head = channel === "group" ? "【校园拼单·临期转手】" : "【临期转手·低价出】";
  return `${head}\n${lines.join("、")}\n合计约 ${fmtMoney(total)}，宿舍自取～`;
}