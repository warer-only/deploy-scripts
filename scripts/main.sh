#!/bin/bash
# ============================================
# 应用部署脚本 (main.sh)
# 部署项目文件 / 配置数据库 / 启动服务
# 用法: bash main.sh <DB_PASSWORD> <ENV_B64>
#   DB_PASSWORD - 数据库密码
#   ENV_B64     - .env 文件内容的 base64 编码
# ============================================
DB_PWD="${1:-Hell0@MaiDong}"
ENV_B64="$2"

REMOTE_DIR="/var/www/app"
DB_NAME="app_prod"
DB_USER="app_user"

log() { echo "[$(date '+%H:%M:%S')] $1"; }
step() { log "===== $1 ====="; }

mysql_cmd() {
  mysql -u root -p"${DB_PWD}" -e "$1" 2>/dev/null || mysql -e "$1"
}

# ---------- 1. 下载并部署项目文件 ----------
step "下载项目包"
PACKAGE_URL="https://github.com/warer-only/deploy-scripts/raw/main/app.zip"
wget -nv --timeout=60 --tries=3 --no-cache "${PACKAGE_URL}" -O /tmp/app.zip
file /tmp/app.zip | grep -q 'Zip archive' || { log "下载失败或非ZIP格式"; exit 1; }
log "项目包下载成功"

step "部署项目文件"
mkdir -p "${REMOTE_DIR}"
rm -rf "${REMOTE_DIR}/src" "${REMOTE_DIR}/ecosystem.config.js" "${REMOTE_DIR}/package.json" 2>/dev/null || true
unzip -o /tmp/app.zip -d "${REMOTE_DIR}/"
chown -R root:root "${REMOTE_DIR}"
rm -f /tmp/app.zip

# ---------- 2. 安装依赖 ----------
step "安装项目依赖"
cd "${REMOTE_DIR}"
npm config set registry https://registry.npmmirror.com
npm install --production 2>&1 | tail -5
npm config set registry https://registry.npmjs.org

# ---------- 3. 数据库配置 ----------
step "配置数据库和用户"
mysql_cmd "CREATE DATABASE IF NOT EXISTS ${DB_NAME} CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci; \
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED WITH mysql_native_password BY '${DB_PWD}'; \
ALTER USER '${DB_USER}'@'localhost' IDENTIFIED WITH mysql_native_password BY '${DB_PWD}'; \
GRANT ALL PRIVILEGES ON ${DB_NAME}.* TO '${DB_USER}'@'localhost'; \
GRANT PROCESS ON *.* TO '${DB_USER}'@'localhost'; FLUSH PRIVILEGES;"

# ---------- 4. 导入数据库 ----------
step "导入数据库"
cd "${REMOTE_DIR}"
if [ -f production_database.sql ]; then
  # 去掉 SQL 中的 CREATE DATABASE / USE / DROP DATABASE，确保导入目标库
  sed -i '/^CREATE DATABASE /d; /^USE `/d; /^\/\*!40000 DROP DATABASE/d; /^-- Current Database/d' production_database.sql
  mysql -u root -p"${DB_PWD}" "${DB_NAME}" < production_database.sql 2>/dev/null || mysql "${DB_NAME}" < production_database.sql
  mysql_cmd "GRANT ALL PRIVILEGES ON ${DB_NAME}.* TO '${DB_USER}'@'localhost'; GRANT PROCESS ON *.* TO '${DB_USER}'@'localhost'; FLUSH PRIVILEGES;"
  TBL=$(mysql -u root -p"${DB_PWD}" -se "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${DB_NAME}'" 2>/dev/null)
  log "数据库导入完成, 表数量: ${TBL}"
  rm -f production_database.sql
  log "SQL文件(含密钥)已清理"
else
  log "未找到 production_database.sql, 跳过导入"
fi

# ---------- 5. 创建 .env ----------
step "创建环境配置"
if [ -n "${ENV_B64}" ]; then
  echo "${ENV_B64}" | base64 -d > "${REMOTE_DIR}/.env"
  log ".env 已写入"
else
  log "警告: 未提供 ENV_B64, 跳过 .env 创建"
fi

# ---------- 6. 工作目录 ----------
step "创建工作目录"
cd "${REMOTE_DIR}"
mkdir -p logs uploads

# ---------- 7. 启动服务 ----------
step "启动服务"
cd "${REMOTE_DIR}"
pm2 delete app panel 2>/dev/null || true
pm2 start ecosystem.config.js --env production
pm2 save

# ---------- 8. 管理命令 ----------
step "创建管理命令"
cat > /usr/local/bin/svc-start << 'CMDEOF'
#!/bin/bash
cd /var/www/app && pm2 start ecosystem.config.js --env production
CMDEOF
cat > /usr/local/bin/svc-stop << 'CMDEOF'
#!/bin/bash
pm2 stop app panel
CMDEOF
cat > /usr/local/bin/svc-restart << 'CMDEOF'
#!/bin/bash
pm2 restart app panel
CMDEOF
cat > /usr/local/bin/svc-logs << 'CMDEOF'
#!/bin/bash
pm2 logs
CMDEOF
cat > /usr/local/bin/svc-status << 'CMDEOF'
#!/bin/bash
pm2 status
CMDEOF
chmod +x /usr/local/bin/svc-* 2>/dev/null || true

# ---------- 9. 验证 ----------
step "验证服务状态"
sleep 4
echo "--- PM2 状态 ---"
pm2 status
echo "--- 端口检测 ---"
curl -s -o /dev/null -w "主服务(3000): %{http_code}\n" http://127.0.0.1:3000 || echo "主服务未响应"
curl -s -o /dev/null -w "后台(3001): %{http_code}\n" http://127.0.0.1:3001 || echo "后台未响应"

log "========== 应用部署完成 =========="
