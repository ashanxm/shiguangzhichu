// 轻量动效层：入场错峰、数字滚动、按钮水波纹、视图切换
// 约定：动画只做增强——不出现「必须等 JS 加类才可见」的元素，JS 失败时内容照常显示

const reduceMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches;

// 需要错峰入场的元素（同父级内按顺序递增延迟）
const STAGGER_SELECTORS = [
  ".card",
  ".stat-grid > .stat-card",
  ".mp-list > .mp-row",
  ".inv-item",
  ".chips > .chip",
  ".bar-chart .bar"
];

function applyStagger(root) {
  if (reduceMotion()) return;
  for (const sel of STAGGER_SELECTORS) {
    root.querySelectorAll(sel).forEach((el) => {
      if (el.dataset.fxIndex) return;
      const siblings = el.parentElement ? [...el.parentElement.children] : [el];
      const idx = Math.max(0, siblings.indexOf(el));
      el.style.setProperty("--i", String(Math.min(idx, 9)));
      el.dataset.fxIndex = "1";
    });
  }
}

// 数字滚动：元素文本已是最终值，动画从 0 递增到该值（失败即保留原值）
function countUp(el) {
  if (el.dataset.fxCounted) return;
  const target = Number(el.textContent.trim());
  if (!Number.isFinite(target)) return;
  el.dataset.fxCounted = "1";
  if (reduceMotion() || target === 0) return;

  const duration = 680;
  const start = performance.now();
  const tick = (now) => {
    const p = Math.min(1, (now - start) / duration);
    const eased = 1 - Math.pow(1 - p, 3);
    el.textContent = String(Math.round(target * eased));
    if (p < 1) requestAnimationFrame(tick);
  };
  el.textContent = "0";
  requestAnimationFrame(tick);
}

function enhance(root) {
  applyStagger(root);
  root.querySelectorAll(".stat-card .num").forEach(countUp);
}

// 水波纹：全局委托一次，按钮被按下时从指针位置扩散
let rippleInstalled = false;
function installRipple() {
  if (rippleInstalled) return;
  rippleInstalled = true;
  if (reduceMotion()) return;

  document.addEventListener("pointerdown", (e) => {
    const el = e.target.closest("button, .btn, .chip, .inv-op, .mp-back");
    if (!el || el.disabled) return;
    const rect = el.getBoundingClientRect();
    if (!rect.width) return;
    const size = Math.max(rect.width, rect.height) * 2;
    const dot = document.createElement("span");
    dot.className = "fx-ripple";
    dot.style.width = dot.style.height = `${size}px`;
    dot.style.left = `${e.clientX - rect.left - size / 2}px`;
    dot.style.top = `${e.clientY - rect.top - size / 2}px`;
    el.appendChild(dot);
    dot.addEventListener("animationend", () => dot.remove(), { once: true });
  });
}

// 视图切换：整块内容轻微上浮淡入（标签页切换时有连续感）
export function playViewEnter(view) {
  if (!view || reduceMotion() || typeof view.animate !== "function") return;
  view.animate(
    [
      { opacity: 0, transform: "translate3d(0, 10px, 0)" },
      { opacity: 1, transform: "translate3d(0, 0, 0)" }
    ],
    { duration: 340, easing: "cubic-bezier(0.25, 1, 0.5, 1)" }
  );
}

// 顶部品牌头：滚动后收窄并加深投影，让页面有「呼吸」感
function installHeaderScroll(header) {
  if (!header) return;
  let raf = 0;
  const sync = () => {
    header.classList.toggle("scrolled", window.scrollY > 8);
    raf = 0;
  };
  window.addEventListener(
    "scroll",
    () => {
      if (!raf) raf = requestAnimationFrame(sync);
    },
    { passive: true }
  );
  sync();
}

export function installMotion() {
  const view = document.getElementById("view");
  if (!view) return;
  installRipple();
  installHeaderScroll(document.querySelector(".app-header"));

  // 任何一次 innerHTML 重绘后自动补挂动效（模块内部重渲染也能生效）
  let raf = 0;
  const schedule = () => {
    if (raf) return;
    raf = requestAnimationFrame(() => {
      raf = 0;
      try {
        enhance(view);
      } catch {
        // 动效失败不影响内容
      }
    });
  };
  try {
    enhance(view);
    new MutationObserver(schedule).observe(view, { childList: true, subtree: true });
  } catch {
    // 环境不支持 MutationObserver 时退化为仅首屏动效
  }
}