import { renderRecommend } from "./modules/recommend/index.js";
import { renderMealplan } from "./modules/mealplan/index.js";
import { renderInventory } from "./modules/inventory/index.js";
import { renderDiary } from "./modules/diary/index.js";
import { renderNutrition } from "./modules/nutrition/index.js";
import { renderPurchase } from "./modules/purchase/index.js";
import { renderResale } from "./modules/resale/index.js";
import { renderSettings } from "./modules/settings/index.js";
import { renderAuth } from "./modules/auth/index.js";
import { playViewEnter } from "./utils/motion.js";
import { authService } from "./services/authService.js";

const routes = {
  "/": renderRecommend,
  "/mealplan": renderMealplan,
  "/inventory": renderInventory,
  "/diary": renderDiary,
  "/nutrition": renderNutrition,
  "/purchase": renderPurchase,
  "/resale": renderResale,
  "/settings": renderSettings,
  "/login": renderAuth
};

export function initRouter(store) {
  const render = () => {
    const hash = location.hash.replace(/^#/, "") || "/";
    // 旧链接兼容：#/dashboard 已并入日记页
    if (hash === "/dashboard") {
      location.replace("#/diary");
      return;
    }
    const view = document.getElementById("view");
    if (!view) return;

    // 登录守卫：未登录且没选游客模式 → 只能停在登录页
    const loggedIn = !!store.getState().user;
    const authed = loggedIn || authService.isGuest();
    if (!authed && hash !== "/login") {
      location.hash = "#/login";
      return;
    }
    if (loggedIn && hash === "/login") {
      location.hash = "#/";
      return;
    }

    const fn = routes[hash] || routes["/"];
    document.body.classList.toggle("auth-mode", hash === "/login");
    view.innerHTML = "";
    fn(view, store.getState(), store);
    playViewEnter(view);
    document.querySelectorAll(".tabbar a").forEach((a) => {
      const on = a.getAttribute("href") === "#" + hash;
      a.classList.toggle("active", on);
      if (on) a.setAttribute("aria-current", "page");
      else a.removeAttribute("aria-current");
    });
  };
  window.addEventListener("hashchange", render);
  render();
}