import { CONFIG } from "../config.js";
import { http, AppError } from "./http.js";
import { isBasicSeasoning } from "../utils/seasoning.js";

// API Key 由后端代理注入，前端不再持有 Key，请求统一走 /api/glm/*

const SCENE_LABEL = {
  fatLoss: "减脂期，要求低卡高蛋白",
  examWeek: "考试周，要求省时省力、扛饿补脑",
  dorm: "宿舍党，器具受限、小份量、速食",
  onePerson: "一人食，不浪费、有花样"
};

export function buildPrompt(scene, budget = 0, exclude = [], candidates = []) {
  const budgetRule = budget > 0
    ? `预算：每道菜的食材成本控制在 ${budget} 元以内，优先选择当季、便宜的食材，避免高价食材。`
    : "预算：不限制价格，但以家常食材为主。";
  const excludeRule = exclude.length
    ? `用户此前已看过这些菜（本次全部避开，不要近义换名重复）：${exclude.slice(0, 20).join("、")}。`
    : "";
  const candidateRule = candidates.length
    ? `只能从以下有真实做法的家常菜中挑选，菜名保持一致，不得发明候选之外的菜：${candidates.slice(0, 120).join("、")}。`
    : "";
  return [
    `你是专业营养师与厨师。用户上传了冰箱/食材照片，场景为：${SCENE_LABEL[scene] || "日常"}。`,
    budgetRule,
    excludeRule,
    candidateRule,
    "请先识别照片中的食材，再基于这些食材推荐菜谱。",
    "严格只输出一个 JSON 对象，不要输出任何 JSON 之外的文字，结构如下：",
    "{",
    '  "detectedIngredients": ["食材1", "食材2"],   // 你从照片中识别到的食材清单，需准确',
    '  "recipes": [',
    "    {",
    '      "name": "菜名", "reason": "推荐理由", "cookTime": 15,',
    '      "difficulty": "easy", "calories": 300, "protein": 20,',
    '      "tags": ["家常", "快手"],',
    '      "ingredients": [{"name": "西红柿", "amount": 2, "unit": "个", "owned": true}],',
    '      "steps": ["步骤1", "步骤2"]',
    "    }",
    "  ]",
    "}",
    "difficulty 只能是 easy / medium / hard；recipes 恰好 4 个。",
    "菜名要短：不超过 6 个汉字，只体现主要食材 + 做法（如「番茄炒蛋」「醋溜土豆丝」）；不要罗列全部食材，不要用「｜」、顿号或加长修饰拼接标题。",
    "同一批 4 道菜的烹饪方式必须分散：炒、蒸煮、炖汤、烤、凉拌等，同类最多 1 道；绝对不要 4 道都是汤羹或都是烤箱菜。",
    "前 3 道必须只用照片中已有的食材；第 4 道是「混搭创意菜」：在已有食材基础上，额外加入 1-2 种照片中没有、需要另外购买的常见食材，让菜品更完整。",
    "每个 ingredient 必须带 owned 字段：true 表示冰箱里已有，false 表示需要另外购买。前 3 道全部为 true；第 4 道至少 1 项为 false。",
    "请尽力识别照片中所有可见食材，即使模糊也给出最可能的名称，detectedIngredients 至少列出 1 项。",
    "为控制篇幅（输出上限有限）：每道菜的 steps 只给 3 步、每步不超过 15 字；reason 不超过 20 字；tags 最多 2 个；ingredients 只列主料与主要配菜，不要列盐、糖、酱油、醋、油等基础调料。"
  ].join("\n");
}

// 识别库存：传图返回食材清单（供拍照入库确认）
// 注意：prompt 风格对齐 buildPrompt（荐菜页已验证能识别真实照片），
// 更积极引导模型输出，避免"若无法识别返回空数组"的消极暗示
export function buildInventoryPrompt() {
  return [
    "你是食材识别助手。用户上传了冰箱 / 食材照片。",
    "请尽可能多地识别照片中能看到的每一种食材。哪怕模糊也要尽力识别出名称。",
    "严格只输出一个 JSON 对象，不要输出任何 JSON 之外的文字：",
    "{",
    '  "items": [',
    "    {",
    '      "name": "食材的中文名称，如西红柿",',
    '      "quantity": 1,',
    '      "unit": "单位，如 个/斤/盒/袋；不确定填空字符串",',
    '      "category": "分类，蔬菜/肉蛋/水果/主食/调料/其他",',
    '      "storage": "fridge(冷藏)/freezer(冷冻)/pantry(常温)",',
    '      "expiryDays": 3,',
    '      "approxValue": 150,',
    '      "approxUnit": "g"',
    "    }",
    "  ]",
    "}",
    "规则：",
    "- quantity 为你对照片中该食材数量的估算（数字，至少 1）。",
    "- expiryDays 为该食材通常可保存的天数：叶菜 3-5、根茎 7-14、肉蛋 3-7、调料 30+。",
    "- storage 默认 fridge；category 不确定写 其他；unit 不确定写空字符串。",
    "- approxValue + approxUnit：该食材 1 份的大致重量/体积。approxUnit 只能是 g(克)、ml(毫升) 或 count(计数)。",
    "  · 计数类（鸡蛋/西红柿/苹果/黄瓜 → 单个重量用 g）：西红柿 1个≈150g，鸡蛋 1个≈50g，黄瓜 1根≈200g。",
    "  · 包装类（牛奶/酸奶/酱油 → 按常见整份）：牛奶 1袋≈250ml，鸡蛋 1盒≈12个(count)，盐 1袋≈500g。",
    "  · 液体按 ml、固体/粉末按 g、天然计数（个/只/根/盒）优先 g 表示单个重量，实在只有包装份才用 count。",
    "- 不要输出基础调料 / 常备辅料（盐、糖、酱油、生抽、老抽、醋、食用油、料酒、淀粉、花椒、胡椒、味精、鸡精、葱姜蒜、豆瓣酱等），它们属于厨房常备，不需要记录库存。",
    "- 请务必返回至少 1 项，不要返回空数组。"
  ].join("\n");
}

// 解析模型返回的 JSON 对象：{ detectedIngredients, recipes }
// 容错：直接解析 → 去 markdown 围栏 → 括号平衡截取（模型可能多输出 } 或尾随文字）
function balancedJSON(text) {
  const s = text.indexOf("{");
  if (s < 0) return null;
  let depth = 0, inStr = false, esc = false;
  for (let i = s; i < text.length; i++) {
    const ch = text[i];
    if (inStr) {
      if (esc) esc = false;
      else if (ch === "\\") esc = true;
      else if (ch === '"') inStr = false;
      continue;
    }
    if (ch === '"') { inStr = true; continue; }
    if (ch === "{") depth++;
    else if (ch === "}") {
      depth--;
      if (depth === 0) return text.slice(s, i + 1);
    }
  }
  return null;
}

function tryParseJSON(text) {
  if (!text) return null;
  try { return JSON.parse(text); } catch (e) {}
  const stripped = text.replace(/```json/gi, "").replace(/```/g, "").trim();
  try { return JSON.parse(stripped); } catch (e) {}
  // 从首个 { 起做括号配对，截取第一个完整对象（丢弃尾部多余的 } 或文字）
  const frag = balancedJSON(stripped);
  if (frag) {
    try { return JSON.parse(frag); } catch (e) {}
  }
  return null;
}

export function parseRecipes(text) {
  try {
    const obj = tryParseJSON(text);
    if (!obj) return { detectedIngredients: [], recipes: [] };
    const detected = Array.isArray(obj?.detectedIngredients) ? obj.detectedIngredients : [];
    const arr = Array.isArray(obj?.recipes) ? obj.recipes : [];
    return { detectedIngredients: detected, recipes: arr.map(validateRecipe).filter(Boolean) };
  } catch (e) {
    return { detectedIngredients: [], recipes: [] };
  }
}

// 归一化 approxUnit 同义词 → g / ml / count
function normalizeApproxUnit(u) {
  if (!u) return "";
  const s = String(u).trim().toLowerCase();
  if (["g", "克", "gm", "gram", "grams"].includes(s)) return "g";
  if (["ml", "毫升", "milliliter", "milliliters"].includes(s)) return "ml";
  if (["count", "个", "只", "根", "条", "粒", "片", "块"].includes(s)) return "count";
  return "";
}

// 归一化库存识别项：字段缺失时兜底，数量转数字
function normalizeInventoryItem(x) {
  if (!x || !x.name) return null;
  // 基础调料 / 常备辅料不入库存（前端兜底过滤，避免模型未遵守 prompt）
  if (isBasicSeasoning(x.name)) return null;
  const qty = Number(x.quantity);
  // approxValue: AI 可能不给（旧 prompt 没有），不给就为 null 让用户手动补
  const av = Number(x.approxValue);
  const au = normalizeApproxUnit(x.approxUnit);
  return {
    name: String(x.name).trim(),
    quantity: Number.isFinite(qty) && qty > 0 ? qty : 1,
    unit: x.unit ? String(x.unit).trim() : "",
    category: x.category ? String(x.category).trim() : "其他",
    storage: ["fridge", "freezer", "pantry"].includes(x.storage) ? x.storage : "fridge",
    expiryDays: Number.isFinite(Number(x.expiryDays)) ? Math.max(1, Math.round(Number(x.expiryDays))) : 3,
    approxValue: Number.isFinite(av) && av > 0 ? av : null,
    approxUnit: au
  };
}

// 解析识别库存返回的 JSON：{ items: [...] }
export function parseInventory(text) {
  try {
    const cleaned = text.replace(/```json/gi, "").replace(/```/g, "").trim();
    const obj = JSON.parse(cleaned);
    const arr = Array.isArray(obj?.items) ? obj.items : [];
    return { items: arr.map(normalizeInventoryItem).filter(Boolean) };
  } catch (e) {
    return { items: [] };
  }
}

// 归一化食材项：兼容 AI 返回 ["西红柿","鸡蛋"] 或 [{name,amount,unit}] 两种形态，
// 统一成 {name, amount, unit}，供「食材用量 / 采购缺口」链路消费
function normalizeIngredient(x) {
  if (typeof x === "string") return x.trim() ? { name: x.trim(), amount: 1, unit: "" } : null;
  if (x && x.name) {
    const out = { name: String(x.name), amount: Number(x.amount) || 0, unit: x.unit || "" };
    // owned：食材是否已在用户冰箱里（第 4 道混搭菜会同时包含 true / false）
    if (typeof x.owned === "boolean") out.owned = x.owned;
    return out;
  }
  return null;
}

export function validateRecipe(obj) {
  if (!obj || !obj.name) return null;
  return {
    id: "rcp_" + Math.random().toString(36).slice(2, 8),
    name: obj.name,
    scene: obj.scene || "",
    reason: obj.reason || "",
    cookTime: obj.cookTime || 15,
    difficulty: obj.difficulty || "medium",
    calories: obj.calories || 0,
    protein: obj.protein || 0,
    tags: obj.tags || [],
    ingredients: Array.isArray(obj.ingredients) ? obj.ingredients.map(normalizeIngredient).filter(Boolean) : [],
    steps: Array.isArray(obj.steps) ? obj.steps.map((s) => String(s)).filter(Boolean) : [],
    source: "glm4v",
    createdAt: Date.now()
  };
}

// 统一错误类型，便于前端给出可解释提示
export function errorMessage(type) {
  const map = {
    NO_API_KEY: "后端尚未配置 API Key，请联系管理员在服务端 .env 中填写 GLM_API_KEY。",
    NO_IMAGE: "请先上传一张清晰的冰箱 / 食材照片。",
    IMAGE_TOO_LARGE: "图片过大，请压缩后重传（建议 ≤10MB）。",
    HTTP_401: "API Key 无效或已过期，请检查后重试。",
    HTTP_400: "请求参数未被模型接受（如输出长度超限），请重试一次。",
    HTTP_429: "请求过于频繁，请稍等片刻再试。",
    NETWORK: "网络请求失败，请检查网络连接后重试。",
    EMPTY_RESULT: "AI 未能识别出食材，请上传更清晰的照片。",
    PARSE_FAILED: "AI 返回内容解析失败，请重试。",
    UNKNOWN: "识别失败，请稍后重试。"
  };
  return map[type] || map.UNKNOWN;
}

export async function recommend({ imageBase64, scene, budget = 0, extra = "", exclude = [], candidates = [] }) {
  const imgBytes = imageBase64 ? Math.round((imageBase64.length * 3) / 4) : 0;

  // 前置校验：可解释失败，不静默走 fallback（Key 由后端保证，前端不校验）
  if (!imageBase64) return { ok: false, error: { type: "NO_IMAGE", message: errorMessage("NO_IMAGE") } };

  const body = {
    model: CONFIG.GLM_MODEL,
    messages: [
      { role: "system", content: buildPrompt(scene, budget, exclude, candidates) + (extra ? "\n补充：" + extra : "") },
      { role: "user", content: [{ type: "image_url", image_url: { url: imageBase64 } }] }
    ],
    // glm-4v 的 max_tokens 上限为 2048，超出会返回 400
    temperature: 0.4,
    max_tokens: 2048
  };

  try {
    console.info("[glm] recommend start", { scene, imageBytes: imgBytes });
    const res = await http.post(CONFIG.GLM_API_BASE + "/chat/completions", body);
    const text = res?.choices?.[0]?.message?.content || "";
    console.info("[glm] response received", { hasContent: !!text, contentLen: text.length });

    const { detectedIngredients, recipes } = parseRecipes(text);
    console.info("[glm] parsed", { detectedCount: detectedIngredients.length, recipeCount: recipes.length });

    if (recipes.length === 0) {
      return { ok: false, error: { type: detectedIngredients.length ? "PARSE_FAILED" : "EMPTY_RESULT", message: errorMessage(detectedIngredients.length ? "PARSE_FAILED" : "EMPTY_RESULT") } };
    }
    return { ok: true, recipes, detectedIngredients };
  } catch (e) {
    console.warn("[glm] recommend failed", { code: e?.code, message: e?.message });
    let type = "UNKNOWN";
    if (e instanceof AppError) {
      if (e.code === "HTTP_503") type = "NO_API_KEY";
      else if (e.code === "HTTP_401") type = "HTTP_401";
      else type = e.code; // 保留 HTTP_400 / HTTP_429 等，便于定位真实原因
    } else if (e?.name === "AbortError") {
      type = "NETWORK";
    }
    return { ok: false, error: { type, message: errorMessage(type) } };
  }
}

// 步骤详解：把简略做法扩写成新手能照做的详细步骤（用户点「详细」时才调用）
export async function expandSteps(recipe) {
  const name = recipe?.name || "这道菜";
  const ings = (recipe?.ingredients || [])
    .map((i) => `${i.name}${i.amount ? " " + i.amount + (i.unit || "") : ""}`)
    .join("、");
  const brief = (recipe?.steps || []).join("；");

  const body = {
    model: CONFIG.GLM_MODEL,
    messages: [
      {
        role: "system",
        content: "你是经验丰富的家常菜厨师，擅长把简略做法写成新手能照着做的详细步骤。只输出 JSON，不要多余文字。"
      },
      {
        role: "user",
        content:
          `菜名：${name}\n食材：${ings || "见菜名"}\n现有简略步骤：${brief || "无"}\n` +
          '请输出 JSON：{"steps":["..."]}。要求：6-8 步；每步 25-50 字；写清火候（大火/中火/中小火）、时间（如"约 2 分钟"）、判断标准（如"边缘金黄""汤汁收浓"）；不要带序号。'
      }
    ],
    temperature: 0.5,
    max_tokens: 1024
  };

  try {
    const res = await http.post(CONFIG.GLM_API_BASE + "/chat/completions", body);
    const text = res?.choices?.[0]?.message?.content || "";
    const obj = tryParseJSON(text);
    const steps = Array.isArray(obj?.steps) ? obj.steps.map((s) => String(s)).filter(Boolean) : [];
    if (!steps.length) return { ok: false, error: { type: "PARSE_FAILED", message: errorMessage("PARSE_FAILED") } };
    return { ok: true, steps };
  } catch (e) {
    let type = "UNKNOWN";
    if (e instanceof AppError) {
      if (e.code === "HTTP_503") type = "NO_API_KEY";
      else if (e.code === "HTTP_401") type = "HTTP_401";
      else type = e.code;
    } else if (e?.name === "AbortError") {
      type = "NETWORK";
    }
    return { ok: false, error: { type, message: errorMessage(type) } };
  }
}

// 拍照识别库存：传图返回食材清单（先确认再入库）
export async function recognizeInventory({ imageBase64 }) {
  const imgBytes = imageBase64 ? Math.round((imageBase64.length * 3) / 4) : 0;
  if (!imageBase64) return { ok: false, error: { type: "NO_IMAGE", message: errorMessage("NO_IMAGE") } };

  const body = {
    model: CONFIG.GLM_MODEL,
    messages: [
      { role: "system", content: buildInventoryPrompt() },
      { role: "user", content: [{ type: "image_url", image_url: { url: imageBase64 } }] }
    ],
    temperature: 0.3,
    max_tokens: 2048
  };

  try {
    console.info("[glm] recognizeInventory start", { imageBytes: imgBytes });
    const res = await http.post(CONFIG.GLM_API_BASE + "/chat/completions", body);
    const text = res?.choices?.[0]?.message?.content || "";
    console.info("[glm] recognizeInventory response", { hasContent: !!text, contentLen: text.length });

    const { items } = parseInventory(text);
    console.info("[glm] recognizeInventory parsed", { itemCount: items.length });

    if (items.length === 0) {
      return { ok: false, error: { type: "EMPTY_RESULT", message: errorMessage("EMPTY_RESULT") } };
    }
    return { ok: true, items };
  } catch (e) {
    console.warn("[glm] recognizeInventory failed", { code: e?.code, message: e?.message });
    let type = "UNKNOWN";
    if (e instanceof AppError) {
      if (e.code === "HTTP_503") type = "NO_API_KEY";
      else if (e.code === "HTTP_401") type = "HTTP_401";
      else type = e.code; // 保留 HTTP_400 / HTTP_429 等，便于定位真实原因
    } else if (e?.name === "AbortError") {
      type = "NETWORK";
    }
    return { ok: false, error: { type, message: errorMessage(type) } };
  }
}

// 换一批：沿用上一轮识别出的食材，纯文本再推荐（不重复识别图片）
export function buildVariationPrompt({ ingredients, exclude = [], scene, budget = 0, focus = "", candidates = [] }) {
  const budgetRule = budget > 0
    ? `预算：每道菜的食材成本控制在 ${budget} 元以内。`
    : "预算：不限制价格，以家常食材为主。";
  const excludeRule = exclude.length
    ? `已推荐过以下菜（请全部避开）：${exclude.slice(0, 20).join("、")}。不要用近义换名重复（例如「番茄炒蛋」与「西红柿炒鸡蛋」视为同一道）。`
    : "请推荐 4 道菜。";
  const focusRule = focus
    ? `本批请侧重：${focus}（若现有食材不适合可忽略此项）。不要 4 道都是同一种做法，汤羹和烤箱菜各最多 1 道。`
    : "";
  const candidateRule = candidates.length
    ? `只能从以下有真实做法的家常菜中挑选，菜名保持一致，不得发明候选之外的菜：${candidates.slice(0, 120).join("、")}。`
    : "";
  return [
    `你是专业营养师与厨师。用户冰箱现有食材：${ingredients.join("、")}。`,
    `场景：${SCENE_LABEL[scene] || "日常"}。`,
    budgetRule,
    excludeRule,
    focusRule,
    candidateRule,
    "第 1-3 道只用现有食材；第 4 道是「混搭创意菜」：在现有食材基础上，额外加入 1-2 种现有食材列表里没有、需要另购的常见食材。",
    "每个 ingredient 必须带 owned 字段：true 表示冰箱里已有，false 表示需要另外购买。前 3 道全部为 true；第 4 道至少 1 项为 false。",
    "这几道菜之间也要有明显差异：主料不同，烹饪方式至少 2 种（炒 / 蒸 / 煮 / 凉拌 / 烤 / 炖）。",
    "同一批里汤羹最多 1 道、烤箱类最多 1 道，绝对不要整批都是汤或都是烤箱菜。",
    "菜名要短：不超过 6 个汉字，只体现主要食材 + 做法；不要罗列全部食材，不要用「｜」、顿号或加长修饰拼接标题。",
    "严格只输出一个 JSON 对象，不要输出任何 JSON 之外的文字：",
    '{"recipes":[{"name":"菜名","reason":"理由","cookTime":15,"difficulty":"easy","calories":300,"protein":20,"tags":["家常"],"ingredients":[{"name":"西红柿","amount":2,"unit":"个","owned":true}],"steps":["步骤1","步骤2"]}]}',
    "difficulty 只能是 easy / medium / hard；recipes 恰好 4 个；每道菜 steps 只给 3 步、每步不超过 15 字；reason 不超过 20 字；tags 最多 2 个；ingredients 只列主料与配菜，不列基础调料。"
  ].filter(Boolean).join("\n");
}

export async function recommendFromIngredients({ ingredients = [], exclude = [], scene = "", budget = 0, focus = "", candidates = [] }) {
  if (!ingredients.length) {
    return { ok: false, error: { type: "EMPTY_RESULT", message: "缺少食材信息，请重新上传照片。" } };
  }
  const body = {
    model: CONFIG.GLM_MODEL,
    messages: [
      { role: "system", content: buildVariationPrompt({ ingredients, exclude, scene, budget, focus, candidates }) },
      { role: "user", content: "请推荐。" }
    ],
    // 提高温度以增加批次间的多样性（max_tokens 仍受 glm-4v 上限 2048 约束）
    temperature: 0.85,
    max_tokens: 2048
  };
  try {
    console.info("[glm] recommendFromIngredients start", { ingredientCount: ingredients.length, excludeCount: exclude.length });
    const res = await http.post(CONFIG.GLM_API_BASE + "/chat/completions", body);
    const text = res?.choices?.[0]?.message?.content || "";
    const { recipes } = parseRecipes(text);
    if (!recipes.length) {
      return { ok: false, error: { type: "PARSE_FAILED", message: errorMessage("PARSE_FAILED") } };
    }
    // 带回原食材，保证下一次「换一批」仍能复用
    return { ok: true, recipes, detectedIngredients: ingredients };
  } catch (e) {
    console.warn("[glm] recommendFromIngredients failed", { code: e?.code, message: e?.message });
    let type = "UNKNOWN";
    if (e instanceof AppError) {
      if (e.code === "HTTP_503") type = "NO_API_KEY";
      else if (e.code === "HTTP_401") type = "HTTP_401";
      else type = e.code; // 保留 HTTP_400 / HTTP_429 等，便于定位真实原因
    } else if (e?.name === "AbortError") {
      type = "NETWORK";
    }
    return { ok: false, error: { type, message: errorMessage(type) } };
  }
}

// 按当前库存反推能做的菜（纯文本，不需要图片）
export function buildInventoryRecipePrompt(names) {
  return [
    "你是专业营养师与厨师。用户厨房现有食材：" + names.join("、") + "。",
    "请基于这些食材推荐 3 道现在就能做的家常菜，尽量只用现有食材；确实需要少量补充也可接受。",
    "严格只输出一个 JSON 对象，不要输出任何 JSON 之外的文字：",
    "{",
    '  "recipes": [',
    "    {",
    '      "name": "菜名", "reason": "为什么适合现在做", "cookTime": 15,',
    '      "difficulty": "easy", "calories": 300, "protein": 20,',
    '      "tags": ["家常", "快手"],',
    '      "ingredients": [{"name": "西红柿", "amount": 2, "unit": "个"}],',
    '      "steps": ["步骤1", "步骤2"]',
    "    }",
    "  ]",
    "}",
    "difficulty 只能是 easy / medium / hard；recipes 恰好 3 个。",
    "ingredients 只列主料和主要配菜，不要列基础调料（盐、糖、酱油、醋、油、料酒、葱姜蒜等）。"
  ].join("\n");
}

export async function recommendFromInventory({ names }) {
  if (!names || !names.length) {
    return { ok: false, error: { type: "EMPTY_RESULT", message: "库存为空，先入库一些食材吧。" } };
  }
  const body = {
    model: CONFIG.GLM_MODEL,
    messages: [
      { role: "system", content: buildInventoryRecipePrompt(names) },
      { role: "user", content: "请推荐。" }
    ],
    temperature: 0.4,
    max_tokens: 2048
  };
  try {
    console.info("[glm] recommendFromInventory start", { itemCount: names.length });
    const res = await http.post(CONFIG.GLM_API_BASE + "/chat/completions", body);
    const text = res?.choices?.[0]?.message?.content || "";
    const { recipes } = parseRecipes(text);
    console.info("[glm] recommendFromInventory parsed", { recipeCount: recipes.length });
    if (!recipes.length) {
      return { ok: false, error: { type: "EMPTY_RESULT", message: errorMessage("EMPTY_RESULT") } };
    }
    return { ok: true, recipes };
  } catch (e) {
    console.warn("[glm] recommendFromInventory failed", { code: e?.code, message: e?.message });
    let type = "UNKNOWN";
    if (e instanceof AppError) {
      if (e.code === "HTTP_503") type = "NO_API_KEY";
      else if (e.code === "HTTP_401") type = "HTTP_401";
      else type = e.code; // 保留 HTTP_400 / HTTP_429 等，便于定位真实原因
    } else if (e?.name === "AbortError") {
      type = "NETWORK";
    }
    return { ok: false, error: { type, message: errorMessage(type) } };
  }
}
