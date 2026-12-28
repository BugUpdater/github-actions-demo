#!/usr/bin/env bash
# CI 侧脚本：写入部署私钥、信任主机指纹并生成 ~/.ssh/config。
# 之后所有步骤统一用 `ssh deploy-target ...` / `scp ... deploy-target:...` 访问服务器。
#
# 环境变量：
#   SSH_HOST         服务器地址（必填）
#   SSH_USER         登录用户（必填）
#   SSH_PRIVATE_KEY  私钥内容（必填）
#   SSH_PORT         SSH 端口（默认 22）
set -euo pipefail

SSH_HOST="${SSH_HOST:?SSH_HOST is required}"
SSH_USER="${SSH_USER:?SSH_USER is required}"
SSH_PRIVATE_KEY="${SSH_PRIVATE_KEY:?SSH_PRIVATE_KEY is required}"
PORT="${SSH_PORT:-22}"

mkdir -p ~/.ssh
printf '%s\n' "$SSH_PRIVATE_KEY" > ~/.ssh/deploy_key
chmod 600 ~/.ssh/deploy_key
ssh-keyscan -p "$PORT" -H "$SSH_HOST" >> ~/.ssh/known_hosts 2>/dev/null

cat > ~/.ssh/config <<EOF
Host deploy-target
  HostName ${SSH_HOST}
  User ${SSH_USER}
  Port ${PORT}
  IdentityFile ~/.ssh/deploy_key
  BatchMode yes
  ConnectTimeout 15
  ServerAliveInterval 15
  ServerAliveCountMax 8
EOF
chmod 600 ~/.ssh/config

echo "==> SSH 已就绪: ${SSH_USER}@${SSH_HOST}:${PORT}"
