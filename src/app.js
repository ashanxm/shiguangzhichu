// 按时段给一句问候，让首页头部有「今天的温度」而不是固定标语
function greetingOfHour() {
  const h = new Date().getHours();
  if (h < 5) return "🌙 夜深了，简单煮点热的吧";
  if (h < 11) return "🌤️ 早安，看看冰箱里能做点什么";
  if (h < 14) return "☀️ 午饭时间，今天想吃什么";
  if (h < 18) return "🍵 下午好，提前把晚饭备好";
  if (h < 22) return "🌆 晚饭时间，用现成食材开火";
  return "🌙 夜宵也能很轻盈";
}

export function initApp(store) {
  const app = document.getElementById("app");
  app.innerHTML = `
    <header class="app-header">
      <div class="header-top">
        <p class="greet">${greetingOfHour()}</p>
        <a class="user-chip" id="user-chip" href="#/settings" aria-label="账号"></a>
      </div>
      <div class="blob b1" aria-hidden="true"></div>
      <div class="blob b2" aria-hidden="true"></div>
      <h1><span class="logo">🌿</span>食光智厨</h1>
      <p>AI 驱动的一日三餐管家</p>
    </header>
    <main id="view" class="view"></main>
    <nav class="tabbar" aria-label="主导航">
      <a href="#/" class="active" aria-current="page"><span class="ic">🍲</span>荐菜</a>
      <a href="#/inventory"><span class="ic">🧊</span>库存</a>
      <a href="#/diary"><span class="ic">📝</span>日记</a>
      <a href="#/dashboard"><span class="ic">📊</span>看板</a>
      <a href="#/nutrition"><span class="ic">💰</span>账本</a>
      <a href="#/settings"><span class="ic">👤</span>我的</a>
    </nav>
  `;

  // 头部右上角显示当前账号（游客 / 用户名首字），随登录态自动刷新
  const chip = app.querySelector("#user-chip");
  const paintChip = (state) => {
    const user = state.user;
    chip.innerHTML = `<span class="av"></span><span class="nm"></span>`;
    const av = chip.querySelector(".av");
    const nm = chip.querySelector(".nm");
    if (user) {
      av.textContent = (user.username || "我").slice(0, 1).toUpperCase();
      nm.textContent = user.username;
      chip.title = "已登录：" + user.username;
      chip.classList.remove("guest");
    } else {
      av.textContent = "游";
      nm.textContent = "游客";
      chip.title = "游客模式：数据仅存本机";
      chip.classList.add("guest");
    }
  };
  paintChip(store.getState());
  store.subscribe(paintChip);
}