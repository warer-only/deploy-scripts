#!/bin/bash
# ============================================
# 基础环境搭建脚本 (base.sh)
# 安装 Node.js / MySQL / Redis / Nginx / PM2
# 用法: bash base.sh <DB_PASSWORD>
# ============================================
DB_PWD="${1:-Hell0@MaiDong}"

log() { echo "[$(date '+%H:%M:%S')] $1"; }
step() { log "===== $1 ====="; }
die() { log "错误: $1"; exit 1; }

export DEBIAN_FRONTEND=noninteractive

# ---------- 1. 系统更新 ----------
step "更新系统软件包"
apt-get update -y || log "部分源更新失败，继续..."

# ---------- 2. 基础工具 ----------
step "安装基础工具"
apt-get install -y curl wget git unzip nano vim net-tools \
  software-properties-common build-essential apt-transport-https \
  ca-certificates gnupg lsb-release

# ---------- 3. Node.js 20 ----------
step "安装 Node.js 20"
if ! node --version 2>/dev/null | grep -q '^v20'; then
  curl -fsSL https://deb.nodesource.com/setup_20.x | bash - || die "NodeSource 安装失败"
  apt-get install -y nodejs || die "Node.js 安装失败"
fi
log "Node.js $(node --version)"

# ---------- 4. PM2 ----------
step "安装 PM2"
npm install -g pm2
pm2 startup systemd -u root --hp /root 2>/dev/null || true

# ---------- 5. MySQL ----------
step "安装 MySQL"
if ! command -v mysql &>/dev/null; then
  echo "mysql-server mysql-server/root_password password ${DB_PWD}" | debconf-set-selections 2>/dev/null || true
  echo "mysql-server mysql-server/root_password_again password ${DB_PWD}" | debconf-set-selections 2>/dev/null || true
  apt-get install -y mysql-server
fi
systemctl start mysql
systemctl enable mysql

# ---------- 6. MySQL root 密码 ----------
step "配置 MySQL root密码"
mysql -e "ALTER USER 'root'@'localhost' IDENTIFIED WITH mysql_native_password BY '${DB_PWD}'; FLUSH PRIVILEGES;" 2>/dev/null || true

# ---------- 7. Redis ----------
step "安装 Redis"
apt-get install -y redis-server
systemctl start redis-server
systemctl enable redis-server

# ---------- 8. Redis 持久化 ----------
step "配置 Redis 持久化"
cp /etc/redis/redis.conf /etc/redis/redis.conf.bak 2>/dev/null || true
sed -i 's/^# save 900 1/save 900 1/; s/^# save 300 10/save 300 10/; s/^# save 60 10000/save 60 10000/' /etc/redis/redis.conf
sed -i 's/^appendonly no/appendonly yes/' /etc/redis/redis.conf
grep -q '^appendfsync everysec' /etc/redis/redis.conf || echo 'appendfsync everysec' >> /etc/redis/redis.conf
systemctl restart redis-server 2>/dev/null || true

# ---------- 9. Nginx ----------
step "安装 Nginx"
apt-get install -y nginx
systemctl start nginx
systemctl enable nginx
mkdir -p /var/www/html/.well-known/acme-challenge
chown -R www-data:www-data /var/www/html/.well-known 2>/dev/null || true

# ---------- 10. Certbot ----------
step "安装 SSL 工具"
apt-get install -y certbot python3-certbot-nginx 2>/dev/null || true

# ---------- 11. 防火墙 ----------
step "配置防火墙规则"
apt-get install -y ufw
ufw --force allow 22/tcp
ufw --force allow 80/tcp
ufw --force allow 443/tcp
ufw --force allow 3000/tcp
ufw --force allow 3001/tcp
ufw default deny incoming
ufw default allow outgoing
log "防火墙规则已配置(未启用,请在云安全组放行端口)"

# ---------- 12. 系统优化 ----------
step "优化系统参数"
grep -q 'nofile 65535' /etc/security/limits.conf || {
  echo '* soft nofile 65535' >> /etc/security/limits.conf
  echo '* hard nofile 65535' >> /etc/security/limits.conf
}
grep -q 'vm.overcommit_memory' /etc/sysctl.conf || echo 'vm.overcommit_memory = 1' >> /etc/sysctl.conf
grep -q 'net.core.somaxconn' /etc/sysctl.conf || echo 'net.core.somaxconn = 65535' >> /etc/sysctl.conf
sysctl -p 2>/dev/null || true

log "========== 基础环境搭建完成 =========="
