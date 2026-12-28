#!/usr/bin/env bash
# 服务器端前端部署脚本：由 GitHub Actions 通过 `ssh ... bash -s` 传入执行（不落盘到服务器）。
#
# 流程：解包到独立版本目录 → 校验 → 原子切换软链接 → 清理历史版本。
# 切换前线上一直指向旧版本，解包 / 校验失败不会影响线上。
#
# 目录约定：
#   $RELEASES_DIR/frontend-<version>/     每个版本的完整静态文件
#   $RELEASES_DIR/incoming/               上传包中转目录（用完即删）
#   $CURRENT_LINK -> $RELEASES_DIR/...    nginx root 指向的软链接
#
# 环境变量：
#   RELEASES_DIR   版本归档目录（必填）
#   CURRENT_LINK   nginx root 软链接路径（必填）
#   FRONTEND_TAG   本次版本目录名（必填，如 frontend-v1.0.12）
#   ARCHIVE        上传包路径（必填）
#   COMMIT_SHA     提交 SHA（可选，写入 .deploy-info）
#   KEEP_RELEASES  保留的历史版本数（默认 10）
set -euo pipefail

echo "==> 🌐 部署目标服务器"
echo "    hostname: $(hostname)"
echo "    FQDN    : $(hostname -f 2>/dev/null || echo n/a)"
echo "    内网 IP : $(hostname -I 2>/dev/null || echo n/a)"
echo "    公网 IP : $(curl -s --max-time 3 ifconfig.me 2>/dev/null || echo n/a)"
echo

RELEASES_DIR="${RELEASES_DIR:?RELEASES_DIR is required}"
CURRENT_LINK="${CURRENT_LINK:?CURRENT_LINK is required}"
FRONTEND_TAG="${FRONTEND_TAG:?FRONTEND_TAG is required}"
ARCHIVE="${ARCHIVE:?ARCHIVE is required}"
COMMIT_SHA="${COMMIT_SHA:-unknown}"
KEEP_RELEASES="${KEEP_RELEASES:-10}"

# 版本目录名会拼进路径，只允许安全字符，防止路径穿越
case "$FRONTEND_TAG" in
  *[!A-Za-z0-9._-]*) echo "非法 FRONTEND_TAG: ${FRONTEND_TAG}" >&2; exit 1 ;;
esac

# 保留数量做下限保护，避免误删当前版本
if ! [ "$KEEP_RELEASES" -ge 1 ] 2>/dev/null; then
  KEEP_RELEASES=1
fi

if [ ! -f "$ARCHIVE" ]; then
  echo "找不到上传包: ${ARCHIVE}" >&2
  exit 1
fi

RELEASE_DIR="$RELEASES_DIR/$FRONTEND_TAG"

echo "==> [1/4] 解包到版本目录: ${RELEASE_DIR}"
mkdir -p "$RELEASES_DIR"
rm -rf -- "$RELEASE_DIR"
mkdir -p "$RELEASE_DIR"
tar -xzf "$ARCHIVE" -C "$RELEASE_DIR"

echo "==> [2/4] 校验发布包"
# 必须先有 index.html 才允许上线
if [ ! -f "$RELEASE_DIR/index.html" ]; then
  echo "发布包不完整（缺少 index.html），拒绝切换" >&2
  rm -rf -- "$RELEASE_DIR"
  exit 1
fi
cat > "$RELEASE_DIR/.deploy-info" <<INFO
release=$FRONTEND_TAG
commit=$COMMIT_SHA
deployed_at=$(TZ=Asia/Shanghai date '+%Y-%m-%dT%H:%M:%S%:z')
INFO

echo "==> [3/4] 原子切换软链接（nginx 无感知，毫秒级）"
PREVIOUS=""
if [ -L "$CURRENT_LINK" ]; then
  PREVIOUS="$(readlink -f "$CURRENT_LINK" 2>/dev/null || true)"
fi
mkdir -p "$(dirname "$CURRENT_LINK")"
# 先建临时软链接再 mv -Tf，避免切换瞬间出现空链接
TMP_LINK="$(dirname "$CURRENT_LINK")/.$(basename "$CURRENT_LINK").tmp"
ln -sfn "$RELEASE_DIR" "$TMP_LINK"
mv -Tf "$TMP_LINK" "$CURRENT_LINK"

echo "==> [4/4] 清理上传包与旧版本（保留最近 ${KEEP_RELEASES} 个）"
rm -f -- "$ARCHIVE"
if [ -d "$RELEASES_DIR/incoming" ]; then
  # 顺手清理中断部署残留的上传包（超过 1 天的）
  find "$RELEASES_DIR/incoming" -maxdepth 1 -type f -name '*.tar.gz' -mtime +1 -delete 2>/dev/null || true
fi
cd "$RELEASES_DIR"
ls -1d frontend-* 2>/dev/null | sort -V | head -n -"${KEEP_RELEASES}" | xargs -r rm -rf || true

echo
echo "已切换: ${PREVIOUS:-<无>} -> ${RELEASE_DIR}"
echo "软链接: ${CURRENT_LINK} -> ${RELEASE_DIR}"
