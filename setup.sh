#!/usr/bin/env bash
# 用 gh CLI 批量配置当前环境（SCOPE）的 Secrets / Variables
set -euo pipefail

REPO=$(git remote get-url origin | sed -E 's#(git@|https://)github\.com[:/]##; s#\.git$##')

# SCOPE="production"
SCOPE="staging"

gh secret set SSH_HOST --repo "$REPO" --env "$SCOPE" --body "xx.xx.xx.xx"
gh secret set SSH_USER --repo "$REPO" --env "$SCOPE" --body "root"
gh secret set SSH_PORT --repo "$REPO" --env "$SCOPE" --body "22"

# 私钥用文件重定向传入，避免 --body 丢失换行
gh secret set SSH_PRIVATE_KEY --repo "$REPO" --env "$SCOPE" < "$HOME/.ssh/id_rsa"

gh variable set PROJECT_DIR --repo "$REPO" --env "$SCOPE" --body "/opt/github-actions-demo"
gh variable set KEEP_IMAGES --repo "$REPO" --env "$SCOPE" --body "10"
gh variable set KEEP_RELEASES --repo "$REPO" --env "$SCOPE" --body "10"

# gh variable set FRONTEND_PUBLIC_URL --repo "$REPO" --env "$SCOPE" --body "https://biaobai.xyz"
# gh variable set BACKEND_PUBLIC_URL --repo "$REPO" --env "$SCOPE" --body "https://api.biaobai.xyz"
gh variable set FRONTEND_PUBLIC_URL --repo "$REPO" --env "$SCOPE" --body "https://staging.biaobai.xyz"
gh variable set BACKEND_PUBLIC_URL --repo "$REPO" --env "$SCOPE" --body "https://staging-api.biaobai.xyz"

# ---------- 结果确认 ----------
echo ""
echo "==> 当前配置"
gh secret list --repo "$REPO" --env "$SCOPE"
gh variable list --repo "$REPO" --env "$SCOPE"
