export function fmtWeight(g) {
  if (g >= 1000) return `${(g / 1000).toFixed(1)} kg`;
  return `${g} g`;
}

export function fmtMoney(n) {
  return `¥${Number(n).toFixed(2)}`;
}

export function fmtNum(n, digits = 1) {
  return Number(n).toFixed(digits);
}