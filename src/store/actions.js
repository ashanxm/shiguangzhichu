import { daysLeft } from "../utils/date.js";
import { genId } from "../utils/id.js";

export const initialState = {
  user: null,
  inventory: [],
  diary: [],
  recipes: [],
  nutritionLog: [],
  tags: [],
  settings: { expiryThresholdDays: 3, dailyBudget: 50, defaultScene: "onePerson", theme: "light", dataRetentionDays: 90 },
  ui: { loading: false, recommendResult: null, selectedRecipe: null, filters: { tags: [], category: null } }
};

export default {
  // 登录成功：用该账号的云端（或本机缓存）数据整体替换当前状态
  USER_LOGIN: (s, { user, state }) => ({
    ...initialState,
    ...(state || {}),
    user,
    ui: { ...initialState.ui, ...((state && state.ui) || {}) }
  }),
  INVENTORY_ADD: (s, p) => ({ ...s, inventory: [...s.inventory, { id: genId("ing"), ...p }] }),
  INVENTORY_UPDATE: (s, { id, patch }) => ({ ...s, inventory: s.inventory.map((i) => (i.id === id ? { ...i, ...patch } : i)) }),
  INVENTORY_REMOVE: (s, { id }) => ({ ...s, inventory: s.inventory.filter((i) => i.id !== id) }),
  INVENTORY_CONSUME: (s, items) => {
    const inv = [...s.inventory];
    items.forEach(({ name, amount }) => {
      let rest = amount;
      inv.filter((i) => i.name === name).sort((a, b) => daysLeft(a.expiryDate) - daysLeft(b.expiryDate)).forEach((i) => {
        if (rest <= 0) return;
        const take = Math.min(i.quantity, rest);
        i.quantity -= take;
        i.usedAmount = (i.usedAmount || 0) + take;
        rest -= take;
      });
    });
    return { ...s, inventory: inv.filter((i) => i.quantity > 0) };
  },
  INVENTORY_CHECK_EXPIRY: (s) => {
    const inv = s.inventory.map((i) => {
      if (i.isPantry) return i; // 常备调料不计临期
      const d = daysLeft(i.expiryDate);
      if (d < 0 && !i.isExpired) {
        // 刚过期：累加浪费量，标记 isExpired，quantity 保留（让列表还能看见）
        const wasted = Math.max(0, i.quantity);
        return { ...i, daysLeft: d, isExpired: true, wastedAmount: (i.wastedAmount || 0) + wasted, quantity: wasted };
      }
      return { ...i, daysLeft: d, isExpired: d < 0 || !!i.isExpired };
    });
    return { ...s, inventory: inv };
  },
  INVENTORY_INBOUND: (s, gaps) => ({ ...s, inventory: [...s.inventory, ...gaps.map((g) => ({ id: genId("ing"), name: g.name, category: "其他", quantity: g.gapAmount, unit: g.unit, purchasePrice: g.estPrice || 0, purchaseDate: new Date().toISOString().slice(0, 10), expiryDate: g.expiryDate || new Date(Date.now() + 3 * 86400000).toISOString().slice(0, 10), storage: "fridge", source: "inbound", usedAmount: 0, wastedAmount: 0, tags: [] }))] }),
  // 批量入库（拍照识别确认后）：items 已由页面换算好 expiryDate，此处补默认字段
  INVENTORY_BATCH_ADD: (s, items) => {
    const today = new Date().toISOString().slice(0, 10);
    return { ...s, inventory: [...s.inventory, ...items.map((i) => ({ id: genId("ing"), source: "photo", purchaseDate: today, usedAmount: 0, wastedAmount: 0, tags: [], ...i }))] };
  },
  RECIPE_SET_RESULT: (s, { recipes, detectedIngredients = [] }) => ({ ...s, recipes: [...s.recipes, ...recipes], ui: { ...s.ui, recommendResult: recipes, recommendDetected: detectedIngredients } }),
  RECIPE_CLEAR_RESULT: (s) => ({ ...s, ui: { ...s.ui, recommendResult: null, recommendDetected: [] } }),
  MEALPLAN_CREATE: (s, plan) => ({ ...s, ui: { ...s.ui, selectedRecipe: plan } }),
  DIARY_ADD: (s, entry) => {
    const exists = s.diary.some((d) => d.date === entry.date && d.mealType === entry.mealType);
    if (exists) return s;
    return { ...s, diary: [...s.diary, { id: genId("diary"), ...entry, createdAt: Date.now() }] };
  },
  NUTRITION_LOG_ADD: (s, rec) => ({ ...s, nutritionLog: [...s.nutritionLog, { id: genId("nut"), ...rec }] }),
  TAG_TOGGLE: (s, { tagId }) => ({ ...s, tags: s.tags.map((t) => (t.id === tagId ? { ...t, enabled: !t.enabled } : t)) }),
  SETTINGS_UPDATE: (s, patch) => ({ ...s, settings: { ...s.settings, ...patch } }),
  UI_SET: (s, { key, value }) => ({ ...s, ui: { ...s.ui, [key]: value } })
};