#!/usr/bin/env bash
# 服务器端前端回滚脚本：由 deploy.yml（健康检查失败自动回滚）或 rollback.yml（手动）触发，
# 也可在服务器上手动执行。
#
# 用法：
#   RELEASES_DIR=/opt/github-actions-demo/releases CURRENT_LINK=/var/www/github-actions-demo/current bash remote-frontend-rollback.sh
#       -> 回滚到上一个版本（不做探活）
#   RELEASES_DIR=... CURRENT_LINK=... TARGET_TAG=v1.0.3 bash remote-frontend-rollback.sh
#       -> 切换指定版本（v1.0.3 / frontend-v1.0.3 均可，自动补前缀；可前滚回新版本）
#   RELEASES_DIR=... CURRENT_LINK=... CHECK_URL=https://demo.example.com bash remote-frontend-rollback.sh
#       -> 切换后额外探活
#
# 环境变量：
#   RELEASES_DIR  版本归档目录（必填）
#   CURRENT_LINK  nginx root 软链接路径（必填）
#   TARGET_TAG    目标版本（可选，留空=上一个版本）。
#                 可写 frontend-v1.0.3、v1.0.3、1.0.3，均会归一成 frontend-v1.0.3
#   CHECK_URL     切换后探活地址（可选，默认不探活）。
#                 nginx 只允许域名访问、IP 直连禁用时不要传 http://127.0.0.1/，只能传域名地址
set -euo pipefail

echo "==> 🌐 回滚目标服务器"
echo "    hostname: $(hostname)"
echo "    FQDN    : $(hostname -f 2>/dev/null || echo n/a)"
echo "    内网 IP : $(hostname -I 2>/dev/null || echo n/a)"
echo "    公网 IP : $(curl -s --max-time 3 ifconfig.me 2>/dev/null || echo n/a)"
echo

RELEASES_DIR="${RELEASES_DIR:?RELEASES_DIR is required}"
CURRENT_LINK="${CURRENT_LINK:?CURRENT_LINK is required}"
TARGET_TAG="${TARGET_TAG:-}"
CHECK_URL="${CHECK_URL:-}"

if [ ! -d "$RELEASES_DIR" ]; then
  echo "发布目录不存在: ${RELEASES_DIR}" >&2
  exit 1
fi

CURRENT=""
if [ -L "$CURRENT_LINK" ]; then
  CURRENT="$(basename "$(readlink -f "$CURRENT_LINK" 2>/dev/null || echo "")")"
fi

# 目标版本归一：v1.0.3 / 1.0.3 / frontend-v1.0.3 / releases/frontend-v1.0.3/ -> frontend-v1.0.3
normalize_release() {
  local r="$1"
  r="${r%/}"
  case "$r" in
    releases/*) r="${r#releases/}" ;;
  esac
  case "$r" in
    frontend-*) ;;
    *) r="frontend-${r}" ;;
  esac
  printf '%s' "$r"
}

list_releases() {
  (cd "$RELEASES_DIR" && ls -1d frontend-* 2>/dev/null | sort -Vr) | sed 's/^/  /'
}

if [ -n "$TARGET_TAG" ]; then
  ROLLBACK_TAG="$(normalize_release "$TARGET_TAG")"
else
  # 版本目录按版本号倒序，取当前版本之后最新的那个即"上一个版本"
  cd "$RELEASES_DIR"
  ROLLBACK_TAG=""
  while read -r d; do
    if [ "$d" != "$CURRENT" ]; then
      ROLLBACK_TAG="$d"
      break
    fi
  done < <(ls -1d frontend-* 2>/dev/null | sort -Vr)
fi

if [ -z "$ROLLBACK_TAG" ]; then
  echo "✗ 未找到可回滚的版本（当前: ${CURRENT:-<未指向任何版本>}）" >&2
  echo "可用版本（新 -> 旧）：" >&2
  list_releases >&2 || true
  exit 1
fi

case "$ROLLBACK_TAG" in
  *[!A-Za-z0-9._-]*) echo "非法版本标识: ${ROLLBACK_TAG}" >&2; exit 1 ;;
esac

TARGET="$RELEASES_DIR/$ROLLBACK_TAG"
if [ ! -d "$TARGET" ]; then
  echo "✗ 版本目录不存在: ${TARGET}" >&2
  echo "可用版本（新 -> 旧）：" >&2
  list_releases >&2 || true
  exit 1
fi

echo "==> 回滚到: ${ROLLBACK_TAG}"
mkdir -p "$(dirname "$CURRENT_LINK")"
# 与部署相同的原子切换：先建临时软链接再 mv -Tf
TMP_LINK="$(dirname "$CURRENT_LINK")/.$(basename "$CURRENT_LINK").tmp"
ln -sfn "$TARGET" "$TMP_LINK"
mv -Tf "$TMP_LINK" "$CURRENT_LINK"

if [ -n "$CHECK_URL" ]; then
  echo "==> 探活: ${CHECK_URL}"
  sleep 1
  if curl -sf --max-time 10 -o /dev/null "$CHECK_URL"; then
    echo "✓ 前端探活通过"
  else
    echo "✗ 前端探活失败: ${CHECK_URL}" >&2
    exit 1
  fi
fi

echo
echo "已切换: ${CURRENT:-<无>} -> ${ROLLBACK_TAG}"
echo "软链接: ${CURRENT_LINK} -> ${TARGET}"
