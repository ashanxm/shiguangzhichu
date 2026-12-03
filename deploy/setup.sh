#!/usr/bin/env bash
# 食光智厨 一键部署脚本
# 适用：Ubuntu 22.04 / 24.04（腾讯云、阿里云轻量应用服务器均可），root 执行
# 用法：bash setup.sh '<GLM_API_KEY>'
# 说明：脚本会安装 Node 20 + PostgreSQL，克隆代码、构建、注册 systemd 服务，
#      并让应用直接监听 80 端口（无需 Nginx）。重复执行是安全的。
set -euo pipefail

GLM_KEY="${1:-}"
APP_NAME="shiguangzhichu"
APP_DIR="/opt/${APP_NAME}"
REPO_URL="https://github.com/ashanxm/shiguangzhichu.git"
DB_NAME="shiguangzhichu"
DB_USER="shiguang"
RUN_USER="shiguang"
PORT="80"

log() { echo -e "\n\033[32m[部署]\033[0m $1"; }
warn() { echo -e "\033[33m[注意]\033[0m $1"; }

if [ "$(id -u)" -ne 0 ]; then
  echo "请用 root 执行：sudo bash setup.sh '<GLM_API_KEY>'"
  exit 1
fi

# ---------- 1. 系统依赖 ----------
log "更新软件源并安装基础依赖"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq curl git ca-certificates openssl >/dev/null

# ---------- 2. Node 20 ----------
NODE_MAJOR=0
if command -v node >/dev/null 2>&1; then
  NODE_MAJOR=$(node -v | sed 's/^v\([0-9]*\).*/\1/')
fi
if [ "${NODE_MAJOR}" -lt 20 ]; then
  log "安装 Node.js 20"
  curl -fsSL https://deb.nodesource.com/setup_20.x | bash - >/dev/null
  apt-get install -y -qq nodejs >/dev/null
fi
log "Node 版本：$(node -v)  npm：$(npm -v)"

# ---------- 3. PostgreSQL ----------
if ! command -v psql >/dev/null 2>&1; then
  log "安装 PostgreSQL"
  apt-get install -y -qq postgresql >/dev/null
fi
systemctl enable --now postgresql >/dev/null 2>&1 || true

DB_PASS="$(openssl rand -hex 16)"
if sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='${DB_USER}'" | grep -q 1; then
  log "数据库用户已存在，重置密码"
  sudo -u postgres psql -c "ALTER ROLE ${DB_USER} LOGIN PASSWORD '${DB_PASS}';" >/dev/null
else
  log "创建数据库用户与库 ${DB_NAME}"
  sudo -u postgres psql -c "CREATE ROLE ${DB_USER} LOGIN PASSWORD '${DB_PASS}';" >/dev/null
  sudo -u postgres createdb -O "${DB_USER}" "${DB_NAME}"
fi

# ---------- 4. 系统用户与代码 ----------
if ! id -u "${RUN_USER}" >/dev/null 2>&1; then
  useradd -r -m -d "${APP_DIR}" -s /usr/sbin/nologin "${RUN_USER}"
fi

if [ -d "${APP_DIR}/.git" ]; then
  log "更新已有代码"
  git -C "${APP_DIR}" fetch --all -q
  git -C "${APP_DIR}" reset --hard origin/main -q
else
  log "克隆代码到 ${APP_DIR}"
  rm -rf "${APP_DIR}"
  git clone --depth 1 "${REPO_URL}" "${APP_DIR}"
fi
mkdir -p "${APP_DIR}/data"

# ---------- 5. 依赖与构建 ----------
log "安装依赖并构建前端"
cd "${APP_DIR}"
if [ -f package-lock.json ]; then
  npm ci --no-audit --no-fund
else
  npm install --no-audit --no-fund
fi
npm run build

# ---------- 6. 环境变量 ----------
if [ -z "${GLM_KEY}" ] && [ -f "${APP_DIR}/.env" ]; then
  GLM_KEY="$(grep -E '^GLM_API_KEY=' "${APP_DIR}/.env" | cut -d= -f2- || true)"
fi
log "写入 .env"
cat > "${APP_DIR}/.env" <<EOF
PORT=${PORT}
DATABASE_URL=postgresql://${DB_USER}:${DB_PASS}@127.0.0.1:5432/${DB_NAME}
GLM_API_KEY=${GLM_KEY}
GLM_API_BASE=https://open.bigmodel.cn/api/paas/v4
EOF
chmod 600 "${APP_DIR}/.env"

chown -R "${RUN_USER}:${RUN_USER}" "${APP_DIR}"

# ---------- 7. systemd 服务 ----------
log "注册 systemd 服务"
cat > "/etc/systemd/system/${APP_NAME}.service" <<EOF
[Unit]
Description=ShiGuangZhiChu (食光智厨)
After=network.target postgresql.service

[Service]
Type=simple
User=${RUN_USER}
WorkingDirectory=${APP_DIR}
EnvironmentFile=${APP_DIR}/.env
ExecStart=$(command -v node) server/index.js
Restart=always
RestartSec=3
AmbientCapabilities=CAP_NET_BIND_SERVICE
NoNewPrivileges=true

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable "${APP_NAME}" >/dev/null 2>&1
systemctl restart "${APP_NAME}"
sleep 2

# ---------- 8. 防火墙 ----------
if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
  ufw allow 80/tcp >/dev/null 2>&1 || true
fi

# ---------- 结果 ----------
IP="$(curl -s --max-time 5 https://api.ipify.org || hostname -I | awk '{print $1}')"
log "部署完成，服务状态："
systemctl --no-pager --lines=5 status "${APP_NAME}" || true

echo ""
echo "==============================================="
echo "  访问地址： http://${IP}/"
echo "  健康检查： http://${IP}/api/health"
echo "  服务管理： systemctl restart ${APP_NAME}"
echo "  查看日志： journalctl -u ${APP_NAME} -f"
echo "==============================================="
if [ -z "${GLM_KEY}" ]; then
  warn "GLM_API_KEY 为空，AI 荐菜不可用。编辑 ${APP_DIR}/.env 填入后执行 systemctl restart ${APP_NAME}"
fi
warn "如果打不开，请到云控制台「防火墙/安全组」放行 TCP 80 端口"