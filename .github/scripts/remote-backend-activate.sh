#!/usr/bin/env bash
# 服务器端后端激活脚本：健康检查通过后把新版本标记为「当前版本」。
# 由 GitHub Actions 通过 `ssh ... bash -s` 传入执行（不落盘到服务器）。
#
# 动作：
#   1. 写 .deploy-state（当前版本）与 .deploy-state.previous（上一个版本），供失败回滚使用
#   2. gha-demo-backend:latest 指向新版本（宿主机 nginx / 运维习惯 latest）
#   3. 清理旧镜像，仅保留最近 N 个版本
#
# 环境变量：
#   PROJECT_DIR  后端部署目录（必填）
#   BACKEND_TAG  本次激活的镜像 tag（必填）
#   COMMIT_SHA   提交 SHA（可选，写入 .deploy-state）
#   KEEP_IMAGES  保留的镜像版本数（默认 10）
set -euo pipefail

PROJECT_DIR="${PROJECT_DIR:?PROJECT_DIR is required}"
BACKEND_TAG="${BACKEND_TAG:?BACKEND_TAG is required}"
COMMIT_SHA="${COMMIT_SHA:-unknown}"
KEEP_IMAGES="${KEEP_IMAGES:-10}"

case "$BACKEND_TAG" in
  *[!A-Za-z0-9._-]*) echo "非法 BACKEND_TAG: ${BACKEND_TAG}" >&2; exit 1 ;;
esac

# 保留数量做下限保护，避免误删当前版本
if ! [ "$KEEP_IMAGES" -ge 1 ] 2>/dev/null; then
  KEEP_IMAGES=1
fi

STATE_FILE="$PROJECT_DIR/.deploy-state"
PREV_STATE="$PROJECT_DIR/.deploy-state.previous"

ACTIVE_TAG=""
if [ -f "$STATE_FILE" ]; then
  ACTIVE_TAG="$(sed -n 's/^tag=//p' "$STATE_FILE" | head -n 1)"
fi

echo "==> [1/3] 记录版本状态（上一个版本: ${ACTIVE_TAG:-无}）"
printf 'tag=%s\ncommit=%s\ndeployed_at=%s\n' \
  "$BACKEND_TAG" "$COMMIT_SHA" \
  "$(TZ=Asia/Shanghai date '+%Y-%m-%dT%H:%M:%S%:z')" > "$STATE_FILE"
printf 'tag=%s\n' "$ACTIVE_TAG" > "$PREV_STATE"

echo "==> [2/3] gha-demo-backend:latest -> ${BACKEND_TAG}"
docker tag "gha-demo-backend:${BACKEND_TAG}" gha-demo-backend:latest

echo "==> [3/3] 清理旧镜像（保留最近 ${KEEP_IMAGES} 个）"
docker image ls --format '{{.Repository}}:{{.Tag}}' gha-demo-backend | \
  grep -v '<none>' | grep -v latest | sort -t- -k3 -V | head -n -"${KEEP_IMAGES}" | \
  xargs -r docker rmi -f || true

echo
echo "已激活版本: gha-demo-backend:${BACKEND_TAG}"
