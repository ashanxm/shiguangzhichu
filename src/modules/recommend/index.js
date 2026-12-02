import { recommend, recommendFromIngredients } from "../../services/glmService.js";
import { RECIPE_WHITELIST } from "../../data/recipeWhitelist.js";
import { compressImage } from "../../utils/image.js";
import { formatDate, inferMealType } from "../../utils/date.js";
import { skeletonCards } from "../../components/Skeleton.js";

const MAX_FILE_BYTES = 10 * 1024 * 1024; // 10MB

const SCENES = [
  { value: "fatLoss", label: "减脂", icon: "🥗" },
  { value: "examWeek", label: "考试周", icon: "📚" },
  { value: "dorm", label: "宿舍党", icon: "🛏️" },
  { value: "onePerson", label: "一人食", icon: "🍱" }
];

const BUDGETS = [
  { value: 0, label: "不限" },
  { value: 10, label: "≤10 元" },
  { value: 20, label: "≤20 元" },
  { value: 30, label: "≤30 元" },
  { value: 50, label: "≤50 元" }
];

// 模块级缓存：跨路由切换保留上次上传的压缩图，保证「换一批」可用
let cachedImage = "";
// 当前图片是否为「新换的、尚未识别」：为 true 时下次请求必须重新识别图片，不能走换一批
let imageDirty = false;

// 换一批时的差异化侧重（每批轮换，不会连续两批用同一侧重）
const FOCUS_POOL = ["快手小炒", "清淡蒸煮", "凉拌小菜", "汤羹", "一锅出", "烤箱菜", "主食搭配"];
let lastFocus = "";

// 后端累积的真实菜谱标题（豆果美食），后端不可用时退化为仅白名单
let recipeLibrary = [];
let libraryLoaded = false;

async function ensureLibrary() {
  if (libraryLoaded) return;
  libraryLoaded = true;
  try {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 3000);
    const res = await fetch("/api/recipes/library", { signal: ctrl.signal });
    clearTimeout(timer);
    if (res.ok) {
      const data = await res.json();
      recipeLibrary = (data.items || []).map((i) => i.title).filter(Boolean);
    }
  } catch {
    // 忽略：仅使用内置白名单
  }
}

function normName(n) {
  return String(n || "").replace(/[\s·、｜|,，。．.()（）【】\[\]「」]/g, "").toLowerCase();
}

// 甜品 / 烘焙类不算正餐，排到候选池末尾，避免随机打乱后挤占提示词名额
const DESSERT_WORD = /(蛋糕|饼干|面包|吐司|司康|蛋挞|曲奇|布丁|慕斯|泡芙|披萨|马芬|千层|绿豆糕|粽子|奶茶|拿铁|奶昔|甜点|甜品|炸牛奶|松饼|雪糕|冰淇淋|糖水)/;

function shuffle(arr) {
  const a = [...arr];
  for (let i = a.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [a[i], a[j]] = [a[j], a[i]];
  }
  return a;
}

// 候选菜池：白名单 + 真实菜谱库；与冰箱食材相关的排前面
// 先随机打乱再截断：提示词只取前一批候选，打乱后每批看到的子集不同，避免总是那几道热门菜
function buildCandidates(detected = []) {
  const pool = [...new Set([...RECIPE_WHITELIST, ...recipeLibrary].filter(Boolean))];
  const all = [
    ...shuffle(pool.filter((n) => !DESSERT_WORD.test(n))),
    ...shuffle(pool.filter((n) => DESSERT_WORD.test(n)))
  ];
  const related = detected.length
    ? all.filter((n) => detected.some((d) => n.includes(d) || d.includes(n)))
    : [];
  return [...new Set([...related, ...all])].slice(0, 240);
}

export function renderRecommend(container, state, store) {
  container.innerHTML = `
    <div class="card">
      <h3><span class="ic">🍲</span>场景化荐菜</h3>
      <p class="muted">上传清晰的冰箱 / 食材照片 + 选择场景，AI 返回 3 个菜谱</p>
      <label class="upload-zone" for="rec-file" id="rec-zone">
        <span class="ic">📸</span>
        <div class="title">点击上传冰箱 / 食材照片</div>
        <div class="hint">支持 JPG / PNG，≤10MB</div>
        <input type="file" accept="image/*" id="rec-file" class="hidden-file" />
      </label>
      <span id="rec-size" class="muted" style="display:block;margin-top:8px"></span>
      <div style="margin:14px 0 8px;font-size:13px;color:var(--text-soft);font-weight:600">选择用餐场景</div>
      <div class="chips" id="rec-scene">
        ${SCENES.map((s) => `<span class="chip${s.value === "onePerson" ? " active" : ""}" data-scene="${s.value}">${s.icon} ${s.label}</span>`).join("")}
      </div>
      <div style="margin:14px 0 8px;font-size:13px;color:var(--text-soft);font-weight:600">每餐预算</div>
      <div class="chips" id="rec-budget">
        ${BUDGETS.map((b) => `<span class="chip${b.value === 20 ? " active" : ""}" data-budget="${b.value}">${b.label}</span>`).join("")}
      </div>
      <button id="rec-go" class="btn-block" style="margin-top:16px" disabled>开始推荐</button>
      <div id="rec-out" style="margin-top:14px"></div>
    </div>`;

  let compressedImg = cachedImage;
  let currentScene = "onePerson";
  let currentBudget = 20;
  let batchCount = 0; // 换一批计数：>0 时提示 AI 返回与之前不同的菜谱
  const fileInput = container.querySelector("#rec-file");
  const zone = container.querySelector("#rec-zone");
  const sizeTip = container.querySelector("#rec-size");
  const goBtn = container.querySelector("#rec-go");
  const out = container.querySelector("#rec-out");

  // 重置上传框：移除图片、恢复占位文字
  function resetZone() {
    zone.classList.remove("has-image");
    const old = zone.querySelector(".preview-img");
    if (old) old.remove();
  }

  // 从其他栏目切回时，恢复上次上传的图片（缓存于模块级，换一批仍可用）
  if (compressedImg) {
    zone.classList.add("has-image");
    const img = document.createElement("img");
    img.className = "preview-img";
    img.src = compressedImg;
    img.alt = "上传预览";
    zone.appendChild(img);
    goBtn.disabled = false;
    sizeTip.textContent = "已保留上次上传的照片（点击图片可更换）";
  }

  // 场景 chip 切换（限定在场景容器内，避免与预算 chip 冲突）
  container.querySelectorAll("#rec-scene .chip").forEach((chip) => {
    chip.onclick = () => {
      container.querySelectorAll("#rec-scene .chip").forEach((c) => c.classList.remove("active"));
      chip.classList.add("active");
      currentScene = chip.dataset.scene;
    };
  });

  // 预算档位 chip 切换
  container.querySelectorAll("#rec-budget .chip").forEach((chip) => {
    chip.onclick = () => {
      container.querySelectorAll("#rec-budget .chip").forEach((c) => c.classList.remove("active"));
      chip.classList.add("active");
      currentBudget = Number(chip.dataset.budget) || 0;
    };
  });

  fileInput.onchange = async () => {
    const file = fileInput.files[0];
    compressedImg = "";
    cachedImage = "";
    resetZone();
    sizeTip.textContent = "";
    goBtn.disabled = true;
    out.innerHTML = "";
    batchCount = 0; // 换了新图片，批次重新计数
    if (!file) return;

    if (file.size > MAX_FILE_BYTES) {
      out.innerHTML = `<p style="color:var(--danger)">图片过大（${(file.size / 1024 / 1024).toFixed(1)}MB），请选择 ≤10MB 的图片。</p>`;
      return;
    }
    try {
      compressedImg = await compressImage(file, { maxSize: 1024, quality: 0.8 });
      cachedImage = compressedImg;
      const bytes = Math.round((compressedImg.length * 3) / 4);
      // 图片留在绿框内，隐藏原有占位文字（input 仍在 label 内，点击图片可更换）
      zone.classList.add("has-image");
      const img = document.createElement("img");
      img.className = "preview-img";
      img.src = compressedImg;
      img.alt = "上传预览";
      zone.appendChild(img);
      sizeTip.textContent = `原图 ${(file.size / 1024).toFixed(0)} KB → 压缩后 ${(bytes / 1024).toFixed(0)} KB（点击图片可更换）`;
      goBtn.disabled = false;
      // 换了新图片 = 重新开始一轮推荐：清空上一轮的识别结果，避免被误判为「换一批」
      imageDirty = true;
      store.dispatch({ type: "RECIPE_CLEAR_RESULT" });
    } catch (e) {
      resetZone();
      out.innerHTML = `<p style="color:var(--danger)">图片读取失败，请换一张清晰的图片重试。</p>`;
    }
  };

  // 渲染推荐卡片（纯展示，不写 store；首次结果与页面重进后的恢复共用）
  function paintResult({ recipes, detectedIngredients = [] }, { allowRefresh = true } = {}) {
    const detectedHtml = detectedIngredients.length
      ? `<p class="muted">🤖 AI 识别到食材：<b style="color:var(--brand-dark)">${detectedIngredients.join("、")}</b></p>`
      : `<p class="muted" style="color:var(--warn)">⚠️ AI 未能从图中识别到明确食材，菜谱可能不准确，建议重传更清晰的照片。</p>`;

    // 判定食材是否已有：优先用 AI 返回的 owned 字段，否则与识别出的食材做名称比对
    const detectedNames = (detectedIngredients || []).map((s) => String(s));
    const isOwned = (name) => detectedNames.some((d) => d.includes(name) || name.includes(d));

    const cardsHtml = recipes.map((r, idx) => {
      const isMix = idx === 3; // 第 4 道：混搭创意菜（已有 + 需另购）
      const ings = r.ingredients || [];
      const ownedOf = (ing) => (typeof ing.owned === "boolean" ? ing.owned : isOwned(ing.name));
      const missingCount = ings.filter((ing) => !ownedOf(ing)).length;
      const chips = ings
        .map((ing) => {
          const owned = ownedOf(ing);
          const color = owned ? "background:#e8f5e9;color:#2e7d32" : "background:#fff3e0;color:#e65100";
          const amt = ing.amount ? ` ${ing.amount}${ing.unit || ""}` : "";
          return `<span class="tag" style="${color}">${owned ? "✓" : "＋"} ${ing.name}${amt}</span>`;
        })
        .join("");
      return `
      <div class="card"${isMix ? ' style="border-color:#ffb74d;background:#fffdf6"' : ""}>
        ${isMix ? `<div class="tag" style="background:#ffe0b2;color:#e65100;margin-bottom:6px">🔥 混搭灵感${missingCount ? ` · 需补 ${missingCount} 样` : " · 部分食材需另购"}</div>` : ""}
        <b style="font-size:16px;display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap" title="${r.name}">${r.name.length > 6 ? r.name.slice(0, 6) + "…" : r.name}</b>
        <div class="muted" style="margin:3px 0 6px">${r.cookTime} 分钟 · ${r.difficulty} · ${r.calories} kcal · 蛋白 ${r.protein}g</div>
        <p style="margin:0 0 8px;color:var(--text-soft)">${r.reason}</p>
        <div>${(r.tags || []).map((t) => `<span class="tag">${t}</span>`).join("")}</div>
        <div style="display:flex;flex-wrap:wrap;gap:6px;margin-top:8px">${chips}</div>
        <div class="muted" style="margin-top:8px">🥬 ${ings.length} 种食材 · 👨‍🍳 ${(r.steps || []).length} 步</div>
        <button class="btn-block accept-btn" data-idx="${idx}" style="margin-top:12px">${isMix ? "接受混搭推荐 · 生成今餐清单" : "接受推荐 · 生成今餐清单"}</button>
      </div>`;
    }).join("");

    const refreshHtml = allowRefresh
      ? `<button id="rec-refresh" class="btn-block" style="margin-bottom:12px;background:var(--brand-50);color:var(--brand-dark);border:1px solid var(--brand-100)">🍳 换一批推荐</button>`
      : "";

    const legendHtml = recipes.length >= 4
      ? `<p class="muted" style="font-size:12px;margin:0 0 10px">🟢 冰箱已有 · 🟠 需另购（第 4 道为混搭灵感）</p>`
      : "";

    out.innerHTML = refreshHtml + detectedHtml + legendHtml + cardsHtml;

    const refreshBtn = container.querySelector("#rec-refresh");
    if (refreshBtn) refreshBtn.onclick = () => runRecommend();

    container.querySelectorAll(".accept-btn").forEach((btn) => {
      btn.onclick = () => {
        const recipe = recipes[Number(btn.dataset.idx)];
        if (!recipe) return;
        store.dispatch({ type: "MEALPLAN_CREATE", payload: recipe });
        // 接受推荐即计入开火次数（写一条日记；同日同餐别由 DIARY_ADD 去重）
        store.dispatch({
          type: "DIARY_ADD",
          payload: {
            date: formatDate(new Date()),
            mealType: inferMealType(),
            recipeName: recipe.name,
            recipeId: recipe.id,
            calories: recipe.calories,
            protein: recipe.protein,
            ingredients: (recipe.ingredients || []).map((i) => i.name).join("、"),
            source: "recommend"
          }
        });
        location.hash = "#/mealplan";
      };
    });
  }

  // 已推荐过的全部菜名（含当前展示批次）
  function historyNames() {
    const st = store.getState();
    const all = [...(st.recipes || []), ...(st.ui?.recommendResult || [])].map((r) => r.name);
    return [...new Set(all.filter(Boolean))];
  }

  // 过滤结果：历史去重 + 同批去重 + 候选池校验（skipPool 时跳过池校验）+ 同类做法限量
  function applyFilters(result, { skipPool = false } = {}) {
    const hist = new Set(historyNames().slice(-40).map(normName));
    const pool = skipPool ? null : new Set(buildCandidates(result.detectedIngredients || []).map(normName));
    const inPool = (name) => {
      const k = normName(name);
      if (!k) return false;
      if (pool.has(k)) return true;
      for (const p of pool) {
        if (p.length >= 2 && (p.includes(k) || k.includes(p))) return true;
      }
      return false;
    };
    const seen = new Set();
    const fresh = result.recipes.filter((r) => {
      const k = normName(r.name);
      if (!k || hist.has(k) || seen.has(k)) return false;
      if (pool && !inPool(r.name)) return false;
      seen.add(k);
      return true;
    });

    // 同类做法限量：汤羹、烤箱类各最多 2 道，避免整批都是汤或都是烤箱菜
    let soup = 0;
    let oven = 0;
    const balanced = fresh.filter((r) => {
      const n = r.name;
      if (/汤|羹|煲/.test(n)) {
        if (++soup > 2) return false;
      } else if (/烤|焗/.test(n)) {
        if (++oven > 2) return false;
      }
      return true;
    });
    return { balanced, dropped: result.recipes.length - balanced.length };
  }

  // 渲染推荐结果（成功 / 失败通用）：成功时先去重写入 store 再展示
  function renderResult(result, { retried = false } = {}) {
    if (!result.ok) {
      out.innerHTML = `
        <div class="card" style="border-color:var(--danger)">
          <b style="color:var(--danger)">识别未成功</b>
          <p class="muted">${result.error.message}</p>
          <p class="muted" style="font-size:12px">错误类型：${result.error.type}</p>
        </div>`;
      return;
    }

    let { balanced, dropped } = applyFilters(result);

    // 重复过多且未重试过 → 自动再请求一次
    if (balanced.length < 3 && dropped > 0 && !retried) {
      runRecommend({ retried: true });
      return;
    }
    // 重试后仍不足 3 道 → 放宽候选池校验，保证一次能给出多道菜
    if (balanced.length < 3) {
      const loose = applyFilters(result, { skipPool: true });
      if (loose.balanced.length > balanced.length) {
        balanced = loose.balanced;
        dropped = loose.dropped;
      }
    }
    if (!balanced.length) {
      out.innerHTML = `<div class="card" style="border-color:var(--warn)"><b style="color:var(--warn)">本次推荐都与之前重复，已自动丢弃</b><p class="muted">请再点一次「换一批推荐」。</p></div>`;
      return;
    }

    store.dispatch({
      type: "RECIPE_SET_RESULT",
      payload: { recipes: balanced, detectedIngredients: result.detectedIngredients }
    });
    paintResult({ recipes: balanced, detectedIngredients: result.detectedIngredients });
  }

  // 执行推荐：首次需识别图片；「换一批」直接复用上一轮识别出的食材（纯文本，不再次识别）
  async function runRecommend({ retried = false } = {}) {
    await ensureLibrary();
    const st = store.getState();
    const prevDetected = st.ui?.recommendDetected || [];
    const prevNames = (st.ui?.recommendResult || []).map((r) => r.name);
    // 只有「图片没换过」且「已有上一轮结果」才算换一批；换新图后必须重新识别
    const isRefresh = !imageDirty && prevNames.length > 0;
    const hist = historyNames();
    const candidates = buildCandidates(prevDetected);

    if (isRefresh && prevDetected.length) {
      // 排除历史上推荐过的所有菜名（不只上一批），并随机指定一个差异化侧重
      // 侧重轮换：排除上一批用过的，保证不连续出现同类型（如连续两批烤箱菜）
      const pool = FOCUS_POOL.filter((f) => f !== lastFocus);
      const focus = pool[Math.floor(Math.random() * pool.length)];
      lastFocus = focus;
      out.innerHTML = skeletonCards(2, `🍳 沿用上次识别的食材（${prevDetected.join("、")}）· 本批侧重：${focus}`);
      goBtn.disabled = true;
      const refreshBtn = container.querySelector("#rec-refresh");
      if (refreshBtn) refreshBtn.disabled = true;
      const result = await recommendFromIngredients({
        ingredients: prevDetected,
        exclude: hist.slice(-15),
        scene: currentScene,
        budget: currentBudget,
        focus,
        candidates
      });
      goBtn.disabled = false;
      renderResult(result, { retried });
      return;
    }

    // 首次，或上一轮没识别出食材 → 需要重新识别图片
    if (!compressedImg) {
      out.innerHTML = `<p style="color:var(--danger)">请先上传一张照片。</p>`;
      return;
    }
    batchCount++;
    imageDirty = false; // 本轮已按这张图处理
    out.innerHTML = skeletonCards(2, "🔍 正在看照片里的食材");
    goBtn.disabled = true;
    const refreshBtn = container.querySelector("#rec-refresh");
    if (refreshBtn) refreshBtn.disabled = true;

    const result = await recommend({ imageBase64: compressedImg, scene: currentScene, budget: currentBudget, exclude: hist.slice(-15), candidates });
    goBtn.disabled = false;
    renderResult(result, { retried });
  }

  goBtn.onclick = () => runRecommend();

  // 页面重进时恢复上次推荐结果（数据存在 store.ui，不重复写库）
  const savedRecipes = state.ui?.recommendResult;
  if (Array.isArray(savedRecipes) && savedRecipes.length) {
    // 换一批基于已识别的食材，无需图片，因此始终提供该按钮
    batchCount = 1;
    paintResult(
      { recipes: savedRecipes, detectedIngredients: state.ui?.recommendDetected || [] },
      { allowRefresh: true }
    );
  }
}
