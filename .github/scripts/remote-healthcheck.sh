#!/usr/bin/env bash
# 服务器端 HTTP 探活脚本：由 GitHub Actions 通过 `ssh ... bash -s` 传入执行（不落盘到服务器）。
#
# 环境变量：
#   HEALTH_URL  探活地址（必填，如 http://127.0.0.1:8000/healthz）
#   RETRIES     最大尝试次数（默认 20）
#   INTERVAL    每次尝试间隔秒数（默认 3）
set -euo pipefail

HEALTH_URL="${HEALTH_URL:?HEALTH_URL is required}"
RETRIES="${RETRIES:-20}"
INTERVAL="${INTERVAL:-3}"

if ! [ "$RETRIES" -ge 1 ] 2>/dev/null; then
  RETRIES=1
fi

echo "==> 探活: ${HEALTH_URL}（最多 ${RETRIES} 次，间隔 ${INTERVAL}s）"
for i in $(seq 1 "$RETRIES"); do
  if curl -sf --max-time 10 -o /dev/null "$HEALTH_URL"; then
    echo "✓ 健康检查通过 (尝试 ${i})"
    exit 0
  fi
  echo "  等待服务就绪... (${i}/${RETRIES})"
  sleep "$INTERVAL"
done

echo "✗ 健康检查失败: ${HEALTH_URL}" >&2
exit 1
