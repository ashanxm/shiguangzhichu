// 浏览器直连 Neon 的极简 SQL 客户端
// 原理：Neon 提供 HTTP 版 SQL 接口（https://<host>/sql），浏览器可直接 fetch，
//       不需要任何服务器进程。连接串保存在本机 localStorage，不写进代码仓库。
const DB_URL_KEY = "sgzc:dburl";

export function getDbUrl() {
  try {
    return localStorage.getItem(DB_URL_KEY) || "";
  } catch (e) {
    return "";
  }
}

export function setDbUrl(url) {
  try {
    const v = String(url || "").trim();
    if (v) localStorage.setItem(DB_URL_KEY, v);
    else localStorage.removeItem(DB_URL_KEY);
  } catch (e) {
    /* 隐私模式下忽略 */
  }
}

export function hasDbUrl() {
  return !!getDbUrl();
}

// 执行一条 SQL，返回 { rows, rowCount, command }
export async function sql(query, params = []) {
  const conn = getDbUrl();
  if (!conn) {
    const err = new Error("尚未配置数据库连接");
    err.code = "NO_DB";
    throw err;
  }
  let host;
  try {
    host = new URL(conn).host;
  } catch (e) {
    const err = new Error("数据库连接串格式不正确");
    err.code = "BAD_DB_URL";
    throw err;
  }
  const res = await fetch(`https://${host}/sql`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "Neon-Connection-String": conn
    },
    body: JSON.stringify({ query, params })
  });
  const text = await res.text();
  let data = null;
  try {
    data = text ? JSON.parse(text) : {};
  } catch (e) {
    data = null;
  }
  if (!res.ok) {
    const err = new Error((data && (data.message || data.error)) || `数据库请求失败 (${res.status})`);
    err.code = (data && data.code) || "SQL_" + res.status;
    throw err;
  }
  return { rows: (data && data.rows) || [], rowCount: (data && data.rowCount) || 0, command: data && data.command };
}