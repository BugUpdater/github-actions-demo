#!/usr/bin/env bash
# CI 侧脚本：解析本次发布版本号，写入 GITHUB_OUTPUT（outputs.version）。
#
# 版本来源优先级：
#   1. INPUT_TAG（workflow_dispatch 手填）
#   2. GITHUB_REF_NAME 去掉 release/ 前缀（release/v1.2.3 → v1.2.3）
#   3. 兜底：v1.0.${GITHUB_RUN_NUMBER}（自增，天然可排序，适合 main 分支连续部署）
#
# 环境变量：
#   INPUT_TAG       手动触发的 tag 输入（可空）
#   GITHUB_REF_NAME 触发分支名（Actions 内置）
#   GITHUB_RUN_NUMBER 流水线自增号（Actions 内置）
#   GITHUB_OUTPUT   Actions 输出文件（Actions 内置）
set -euo pipefail

INPUT_TAG="${INPUT_TAG:-}"
GITHUB_REF_NAME="${GITHUB_REF_NAME:-}"
GITHUB_RUN_NUMBER="${GITHUB_RUN_NUMBER:-0}"

if [ -n "$INPUT_TAG" ]; then
  VERSION="$INPUT_TAG"
elif [ "${GITHUB_REF_NAME#release/}" != "$GITHUB_REF_NAME" ]; then
  VERSION="${GITHUB_REF_NAME#release/}"
else
  VERSION="v1.0.${GITHUB_RUN_NUMBER}"
fi

# 版本号会拼进镜像 tag / 目录名，只允许安全字符，防止路径穿越与 tag 注入
case "$VERSION" in
  '' | *[!A-Za-z0-9._-]*)
    echo "非法版本号: '${VERSION}'（只允许字母、数字、. _ -）" >&2
    exit 1
    ;;
esac

echo "version=${VERSION}" >> "${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"
echo "==> 版本号: ${VERSION}"
