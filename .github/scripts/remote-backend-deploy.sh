#!/usr/bin/env bash
# 服务器端后端部署脚本：由 GitHub Actions 通过 `ssh ... bash -s` 传入执行（不落盘到服务器）。
#
# 只负责「同步文件 + 构建 + 启动新版本」；健康检查、激活（latest / 状态文件 / 清理旧镜像）
# 由后续步骤完成，健康检查不通过时由 remote-backend-rollback.sh 回滚。
#
# 环境变量：
#   PROJECT_DIR  后端部署目录（必填，含 docker-compose.yml）
#   BACKEND_TAG  本次版本镜像 tag（必填，如 backend-v1.0.12）
#   TARBALL      上传包路径（必填，如 /tmp/backend-deploy-v1.0.12.tgz）
#
# 目录约定（PROJECT_DIR）：
#   .deploy-state           当前生效版本（部署成功后才写入，回滚依据）
#   .deploy-state.previous  上一个生效版本（手动回滚依据）
set -euo pipefail

echo "==> 🌐 部署目标服务器"
echo "    hostname: $(hostname)"
echo "    FQDN    : $(hostname -f 2>/dev/null || echo n/a)"
echo "    内网 IP : $(hostname -I 2>/dev/null || echo n/a)"
echo "    公网 IP : $(curl -s --max-time 3 ifconfig.me 2>/dev/null || echo n/a)"
echo

PROJECT_DIR="${PROJECT_DIR:?PROJECT_DIR is required}"
BACKEND_TAG="${BACKEND_TAG:?BACKEND_TAG is required}"
TARBALL="${TARBALL:?TARBALL is required}"

# tag 会拼进镜像名与命令行，只允许安全字符
case "$BACKEND_TAG" in
  *[!A-Za-z0-9._-]*) echo "非法 BACKEND_TAG: ${BACKEND_TAG}" >&2; exit 1 ;;
esac

if [ ! -f "$TARBALL" ]; then
  echo "找不到上传包: ${TARBALL}" >&2
  exit 1
fi

echo "==> [1/2] 同步后端文件"
mkdir -p "$PROJECT_DIR"
cd "$PROJECT_DIR"
# 清空旧文件，仅保留部署状态文件（业务配置如需保留，可在此加入 ! -name '.env'）
find . -mindepth 1 -maxdepth 1 \
  ! -name '.deploy-state*' \
  -exec rm -rf {} +
tar -xzf "$TARBALL" -C "$PROJECT_DIR"
rm -f -- "$TARBALL"

echo "==> [2/2] 构建并启动后端容器"
# 通过环境变量注入镜像 tag，compose 按 image: gha-demo-backend:${BACKEND_TAG:-latest} 解析
export BACKEND_TAG
docker compose up -d --build backend

echo
echo "已启动容器: gha-demo-backend:${BACKEND_TAG}（等待后续健康检查）"
