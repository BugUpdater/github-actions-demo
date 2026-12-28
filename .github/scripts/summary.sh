#!/usr/bin/env bash
# CI 侧脚本：把部署 / 回滚结论写入 $GITHUB_STEP_SUMMARY（完整日志折叠展示）。
#
# 用法：
#   summary.sh --title "🐳 后端部署" --result success \
#     --field "版本=backend-v1.0.12" --field "commit=abc1234" \
#     --log backend-deploy.log --log backend-health.log
#
# 参数：
#   --title   标题（必填）
#   --result  success | rolled_back | failed（默认 failed）
#   --field   摘要条目，格式 "名称=值"，可重复
#   --log     日志文件路径，可重复；文件不存在则跳过
set -euo pipefail

SUMMARY_FILE="${GITHUB_STEP_SUMMARY:?GITHUB_STEP_SUMMARY is required}"

TITLE="部署摘要"
RESULT="failed"
FIELDS=()
LOGS=()

while [ $# -gt 0 ]; do
  case "$1" in
    --title) TITLE="${2:?--title 缺少取值}"; shift 2 ;;
    --result) RESULT="${2:?--result 缺少取值}"; shift 2 ;;
    --field) FIELDS+=("${2:?--field 缺少取值}"); shift 2 ;;
    --log) LOGS+=("${2:?--log 缺少取值}"); shift 2 ;;
    *) echo "未知参数: $1" >&2; exit 1 ;;
  esac
done

case "$RESULT" in
  success) BADGE="✅ 成功" ;;
  rolled_back) BADGE="⚠️ 健康检查未通过，已自动回滚" ;;
  *) BADGE="❌ 失败" ;;
esac

has_log=0
for f in "${LOGS[@]:-}"; do
  if [ -n "$f" ] && [ -f "$f" ]; then
    has_log=1
  fi
done

{
  echo "### ${TITLE}"
  echo ""
  echo "- 结果：${BADGE}"
  for f in "${FIELDS[@]:-}"; do
    if [ -n "$f" ]; then
      echo "- ${f%%=*}：\`${f#*=}\`"
    fi
  done

  if [ "$has_log" = "1" ]; then
    echo ""
    echo "<details><summary>执行日志</summary>"
    echo ""
    echo '```text'
    for f in "${LOGS[@]:-}"; do
      if [ -n "$f" ] && [ -f "$f" ]; then
        cat "$f"
      fi
    done
    echo '```'
    echo ""
    echo "</details>"
  fi
} >> "$SUMMARY_FILE"
