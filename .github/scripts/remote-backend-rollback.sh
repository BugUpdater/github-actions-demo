#!/usr/bin/env bash
# 服务器端后端回滚脚本：由 deploy.yml（健康检查失败自动回滚）或 rollback.yml（手动）触发，
# 也可在服务器上手动执行。
#
# 目标版本解析优先级：
#   1. TARGET_TAG 显式指定（如 backend-v1.0.12，也可只写 v1.0.12；可前滚回新版本）
#   2. USE_LAST_HEALTHY=1：自动回滚场景。新版本尚未激活，.deploy-state 里就是上一个健康版本
#   3. .deploy-state.previous：手动回滚场景，回到更早的版本
#   4. 兜底：本机镜像 tag 按版本排序取倒数第二（最新一个是刚部署的版本）
#
# 用法：
#   PROJECT_DIR=/opt/github-actions-demo/backend bash remote-backend-rollback.sh
#   PROJECT_DIR=/opt/github-actions-demo/backend TARGET_TAG=v1.0.3 bash remote-backend-rollback.sh
#
# 环境变量：
#   PROJECT_DIR       后端部署目录（必填）
#   TARGET_TAG        目标版本（可选）。可写 backend-v1.0.3、v1.0.3、1.0.3、gha-demo-backend:backend-v1.0.3，
#                     均会归一成 backend-v1.0.3
#   USE_LAST_HEALTHY  1=回滚到 .deploy-state 记录的当前健康版本（默认 0）
#   RETRIES           回滚后健康检查次数（默认 20）
#   INTERVAL          每次间隔秒数（默认 3）
set -euo pipefail

echo "==> 🌐 回滚目标服务器"
echo "    hostname: $(hostname)"
echo "    FQDN    : $(hostname -f 2>/dev/null || echo n/a)"
echo "    内网 IP : $(hostname -I 2>/dev/null || echo n/a)"
echo "    公网 IP : $(curl -s --max-time 3 ifconfig.me 2>/dev/null || echo n/a)"
echo

PROJECT_DIR="${PROJECT_DIR:?PROJECT_DIR is required}"
TARGET_TAG="${TARGET_TAG:-}"
USE_LAST_HEALTHY="${USE_LAST_HEALTHY:-0}"
RETRIES="${RETRIES:-20}"
INTERVAL="${INTERVAL:-3}"

# TARGET_TAG 归一：v1.0.3 / 1.0.3 / backend-v1.0.3 / gha-demo-backend:backend-v1.0.3 -> backend-v1.0.3
if [ -n "$TARGET_TAG" ]; then
  TARGET_TAG="${TARGET_TAG#gha-demo-backend:}"
  case "$TARGET_TAG" in
    backend-* | latest) ;;
    *) TARGET_TAG="backend-${TARGET_TAG}" ;;
  esac
fi

STATE_FILE="$PROJECT_DIR/.deploy-state"
PREV_STATE="$PROJECT_DIR/.deploy-state.previous"

# 读取状态文件里的 tag=（文件不存在 / 为空都返回空串）
read_state_tag() {
  if [ ! -f "$1" ]; then
    return 0
  fi
  sed -n 's/^tag=//p' "$1" | head -n 1
}

CURRENT_TAG="$(read_state_tag "$STATE_FILE")"
PREVIOUS_TAG="$(read_state_tag "$PREV_STATE")"

echo "==> 解析回滚目标（当前: ${CURRENT_TAG:-未知}，上一个: ${PREVIOUS_TAG:-未知}）"
if [ -n "$TARGET_TAG" ]; then
  ROLLBACK_TAG="$TARGET_TAG"
elif [ "$USE_LAST_HEALTHY" = "1" ]; then
  # 部署失败自动回滚：新版本没激活成功，状态文件里的就是最后一个健康版本
  ROLLBACK_TAG="$CURRENT_TAG"
else
  ROLLBACK_TAG="$PREVIOUS_TAG"
  if [ -z "$ROLLBACK_TAG" ] || [ "$ROLLBACK_TAG" = "$CURRENT_TAG" ]; then
    ROLLBACK_TAG=$(docker image ls --format '{{.Tag}}' gha-demo-backend | \
      grep -v '<none>' | grep -v latest | grep '^backend-' | \
      sort -V | tail -n 2 | head -n 1 || true)
  fi
fi

if [ -z "$ROLLBACK_TAG" ]; then
  echo "✗ 未找到可回滚的版本（可能是首次部署，尚未有健康版本）" >&2
  exit 1
fi

case "$ROLLBACK_TAG" in
  *[!A-Za-z0-9._-]*) echo "非法版本标识: ${ROLLBACK_TAG}" >&2; exit 1 ;;
esac

if ! docker image inspect "gha-demo-backend:${ROLLBACK_TAG}" >/dev/null 2>&1; then
  echo "✗ 镜像 gha-demo-backend:${ROLLBACK_TAG} 不存在，可能已被清理（仅保留最近 10 个）" >&2
  echo "可用版本（新 -> 旧）：" >&2
  { docker image ls --format '{{.Tag}}' gha-demo-backend | grep -v '<none>' | grep -v '^latest$' | sort -Vr | sed 's/^/  /' || true; } >&2
  exit 1
fi

echo "==> 回滚到: gha-demo-backend:${ROLLBACK_TAG}"
cd "$PROJECT_DIR"
export BACKEND_TAG="$ROLLBACK_TAG"
docker compose up -d backend

echo "==> 健康检查（${RETRIES} 次 × ${INTERVAL}s）"
healthy=0
for i in $(seq 1 "$RETRIES"); do
  if curl -sf --max-time 10 -o /dev/null http://127.0.0.1:8000/healthz; then
    echo "✓ 健康检查通过 (尝试 ${i})"
    healthy=1
    break
  fi
  echo "  等待后端启动... (${i}/${RETRIES})"
  sleep "$INTERVAL"
done
if [ "$healthy" != "1" ]; then
  echo "✗ 回滚后健康检查失败" >&2
  exit 1
fi

# latest 也指向回滚版，保持一致
docker tag "gha-demo-backend:${ROLLBACK_TAG}" gha-demo-backend:latest

printf 'tag=%s\nrolled_back_from=%s\ndeployed_at=%s\n' \
  "$ROLLBACK_TAG" "${CURRENT_TAG:-unknown}" \
  "$(TZ=Asia/Shanghai date '+%Y-%m-%dT%H:%M:%S%:z')" > "$STATE_FILE"

echo
echo "已回滚: ${CURRENT_TAG:-unknown} -> gha-demo-backend:${ROLLBACK_TAG}"
