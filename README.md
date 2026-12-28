# GitHub Actions 自动部署 demo

把真实项目的 GitHub Actions 部署流程抽取成最小可跑示例：**一个 Python API + 一个单页前端**，
和线上项目用的是同一套部署机制——SSH 免密、上传制品、容器/版本目录、健康检查、健康检查失败自动回滚、部署摘要，
并且拆成 **production / staging 两套环境**，所有配置只从 GitHub **Environment** 取，不读仓库级 Secrets/Variables。

```
浏览器 ──► nginx ──┬── /            → 前端静态文件（软链接指向当前版本目录）
                   └── /api、/healthz → 127.0.0.1:8000（后端容器）
```

## 目录结构

```
.
├── .github/
│   ├── workflows/
│   │   ├── deploy.yml              # production 部署（push release/v* / 手动）
│   │   ├── deploy-staging.yml      # staging 部署（push staging / 手动）
│   │   └── rollback.yml            # 手动回滚（选环境）
│   └── scripts/
│       ├── setup-ssh.sh            # CI 侧：写私钥 + known_hosts + ssh config
│       ├── resolve-version.sh      # CI 侧：解析版本号 → GITHUB_OUTPUT（production 用）
│       ├── summary.sh              # CI 侧：部署结论写入 $GITHUB_STEP_SUMMARY
│       ├── remote-healthcheck.sh   # 服务器端：HTTP 探活（重试）
│       ├── remote-backend-deploy.sh     # 服务器端：同步文件 + compose 构建启动
│       ├── remote-backend-activate.sh   # 服务器端：标记当前版本 + 清理旧镜像
│       ├── remote-backend-rollback.sh   # 服务器端：切回上一健康镜像
│       ├── remote-frontend-deploy.sh    # 服务器端：解包 + 原子切换软链接
│       └── remote-frontend-rollback.sh  # 服务器端：切回上一版本目录
├── backend/
│   ├── app.py                      # GET /api/hello → {"message": "hello github actions"}
│   ├── requirements.txt
│   ├── Dockerfile
│   └── docker-compose.yml
└── frontend/
    ├── index.html                  # 单页，展示接口返回值
    ├── vite.config.js
    ├── package.json
    └── src/{main.js,style.css}
```

## 本地运行

环境要求：Node.js 22.12+（CI 构建使用 Node 24）、pnpm 10（`frontend/package.json` 的 `packageManager` 已固定版本，corepack 会自动切换）、Python 3.12+。

后端（端口 8000）：

```bash
cd backend
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
uvicorn app:app --reload --port 8000
curl http://127.0.0.1:8000/api/hello     # {"message":"hello github actions"}
curl http://127.0.0.1:8000/healthz       # {"status":"ok"}
```

前端（端口 5173，`/api` 自动代理到 8000）：

```bash
cd frontend
pnpm install
pnpm dev
```

也可以用 Docker 起后端：

```bash
cd backend
docker compose up -d --build backend
```

## 两套环境

| | production | staging |
| --- | --- | --- |
| 工作流 | `deploy.yml` | `deploy-staging.yml` |
| 触发 | push `release/v*`、手动 | push `staging`、手动 |
| GitHub Environment | `production` | `staging` |
| 版本号 | 手填 tag → `release/v*` 分支名 → `v1.0.<run_number>` | `staging-<短 SHA>`（同一 commit 重跑覆盖同一版本） |
| 镜像 tag | `gha-demo-backend:backend-v1.0.12` | `gha-demo-backend:backend-staging-a1b2c3d` |
| 前端版本目录 | `frontend-v1.0.12/` | `frontend-staging-a1b2c3d/` |
| 保留份数默认值 | 镜像 10 / 版本 10 | 镜像 3 / 版本 3（磁盘通常更小） |
| 服务器 | 生产机（`PROJECT_DIR` 指向生产目录） | staging 机（`PROJECT_DIR` 指向 staging 目录） |

两个工作流结构完全一致，差别只有：触发分支、版本号规则、`environment:` 名字、保留份数默认值。
所有配置都通过 `environment:` 落到对应环境上：

```yaml
jobs:
  backend:
    environment: staging          # ← 关键：本 job 的 secrets / vars 只从 staging 环境取
    env:
      PROJECT_DIR: ${{ vars.PROJECT_DIR }}
      KEEP_IMAGES: ${{ vars.KEEP_IMAGES || '3' }}
```

> GitHub 的取值顺序是「环境 → 仓库」，环境里没配才会回落到仓库级。
> 因此本 demo 的约定是：**只给两个 Environment 配 Secrets/Variables，仓库级一概不配**，
> 这样仓库级永远没有兜底值，配错环境会立刻在「校验环境变量」步骤失败，而不是悄悄用错服务器的凭据。

## 部署流程

### 触发方式

| 方式 | 行为 |
| --- | --- |
| push 到 `release/v*` | 部署 production 前后端（分支名即版本号，如 `release/v1.2.3` → `v1.2.3`） |
| push 到 `staging` | 部署 staging 前后端 |
| 手动 `Deploy Production` / `Deploy Staging` → component | 可选 `both` / `backend` / `frontend` 单独部署 |
| 手动 `Rollback` → environment + component | 回滚指定环境，可指定版本，不填则回到上一版 |

`main` 是开发主干，合入不触发部署；要上生产就切一个 `release/v*` 分支推上去。

生产版本号优先级：手填 `tag` → `release/v*` 分支名去前缀 → 兜底 `v1.0.${GITHUB_RUN_NUMBER}`（自增、可排序）。
staging 固定 `staging-<短 SHA>`，不再支持手填 tag。

### 后端部署（以 production 为例）

1. `resolve-version.sh` 算版本号，如 `v1.0.12`
2. `setup-ssh.sh` 写私钥、信任主机指纹、生成 `deploy-target` 别名
3. 把 `backend/` 打 tar 包 `scp` 到服务器 `/tmp`
4. `remote-backend-deploy.sh`：清空 `${PROJECT_DIR}/backend`（保留 `.deploy-state*`）→ 解包 → `docker compose up -d --build backend`
5. 探活 `http://127.0.0.1:8000/healthz`（20 次 × 3s），若配了 `BACKEND_PUBLIC_URL` 再走一次端到端探活
6. `remote-backend-activate.sh`：写 `.deploy-state` / `.deploy-state.previous`，`latest` 指向新版本，只保留最近 `KEEP_IMAGES` 个镜像
7. 探活失败 → `remote-backend-rollback.sh` 自动切回上一个健康版本
8. 结束后写 Job Summary（环境、版本、commit、结果、完整日志折叠）

### 前端部署

1. `pnpm install --frozen-lockfile && pnpm build`，构建时注入 `VITE_BUILD_VERSION`
2. 把 `frontend/dist` 打成 `frontend-dist-<version>.tar.gz` 上传到 `${PROJECT_DIR}/releases/incoming/`
3. `remote-frontend-deploy.sh`：解包到 `${PROJECT_DIR}/releases/frontend-<version>/` → 校验 `index.html` → 原子切换软链接 `${PROJECT_DIR}/current` → 清理旧版本（保留最近 `KEEP_RELEASES` 个）
4. 探活 `FRONTEND_PUBLIC_URL`（可选，5 次）；失败 → `remote-frontend-rollback.sh` 切回上一版本

线上始终指向旧版本直到第 3 步的切换瞬间，解包或校验失败不会影响现有服务。

### 发布后的自动化（仅 production）

`deploy.yml` 里还有三个串在部署链路上的 job：

| Job | 作用 | 失败影响 |
| --- | --- | --- |
| 🛡️ `guard`（版本号校验） | 部署前检查 `<version>` 这个 git tag 是否已存在；已存在且指向别的 commit 就直接失败，保证「一个版本号 = 一个不可变构建」；指向同一 commit（重跑）放行 | 直接卡住前后端部署 |
| 🏷️ `create-tags` | 前后端都成功后打 `backend-<version>` / `frontend-<version>` / `<version>` 三个 tag 并推送 | 部署已生效，仅打标失败 |
| 🔀 `merge-release` | 打 tag 成功后把 `release/v*` 以 `--no-ff` 合入 `main`，再删除远程 release 分支；只在 `release/*` 上执行，手动从 main 触发时自动跳过；冲突时保留分支便于人工处理 | 部署与 tag 不受影响 |

所以生产发布的完整链路是：`release/v1.2.3` 推送 → 版本号守卫 → 前后端部署（各含健康检查 / 失败回滚）→ 打 tag → 自动合回 main 并删掉 release 分支。


## 服务器准备（每个环境各一台）

部署根目录用 `PROJECT_DIR` 表示，下面按 `/opt/github-actions-demo` 举例（staging 可换成
`/opt/github-actions-demo-staging`，只要 `PROJECT_DIR` 变量对上即可）：

| 用途 | 路径（脚本自动创建 / 维护） |
| --- | --- |
| 后端（含 docker-compose.yml、`.deploy-state`） | `${PROJECT_DIR}/backend` |
| 前端版本归档 | `${PROJECT_DIR}/releases` |
| nginx root（软链接） | `${PROJECT_DIR}/current` |

```bash
# 1. 部署根目录
mkdir -p /opt/github-actions-demo

# 2. 部署专用用户 + docker 权限（CI 用私钥登录该用户）
adduser --disabled-password --gecos "" deploy
usermod -aG docker deploy

# 3. 把 deploy 公钥写入 ~deploy/.ssh/authorized_keys

# 4. 让部署用户能写部署根目录
chown -R deploy:deploy /opt/github-actions-demo
```

> `remote-*.sh` 里用 `docker compose`，需要 docker 权限；示例把 `deploy` 加进 `docker` 组。
> 如果沿用 root 登录，把该环境的 `SSH_USER` 设为 `root`（不推荐）。

### nginx 配置示例

`/etc/nginx/conf.d/github-actions-demo.conf`：

```nginx
server {
    listen 80;
    server_name demo.example.com;

    root /opt/github-actions-demo/current;
    index index.html;

    location / {
        try_files $uri $uri/ /index.html;
    }

    # 后端 API：只反代 /api 与 /healthz，其余不外露
    location /api/ {
        proxy_pass http://127.0.0.1:8000;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }

    location = /healthz {
        proxy_pass http://127.0.0.1:8000;
    }
}
```

```bash
nginx -t && systemctl reload nginx
```

staging 机同理，只改 `server_name` 与 `root` 指向 staging 的 `${PROJECT_DIR}/current`。

## GitHub 仓库配置

先建两个 Environment：`Settings → Environments → New environment`，分别命名 **production**、**staging**。
**只在这两个环境里配置下面这些值，仓库级 Secrets/Variables 留空。**

### Environment Secrets（两个环境各配一份，值不同）

| Secret | 必填 | 说明 | 示例 |
| --- | --- | --- | --- |
| `SSH_HOST` | ✅ | 该环境服务器地址 | `1.2.3.4` |
| `SSH_USER` | ✅ | 登录用户 | `deploy` |
| `SSH_PRIVATE_KEY` | ✅ | 私钥内容（含 `BEGIN/END` 整段） | `-----BEGIN OPENSSH PRIVATE KEY-----...` |
| `SSH_PORT` | ❌ | SSH 端口，默认 22 | `22` |

### Environment Variables（两个环境各配一份，值不同）

| Variable | 必填 | 说明 | 示例 |
| --- | --- | --- | --- |
| `PROJECT_DIR` | ✅ | 该环境的部署根目录 | production：`/opt/github-actions-demo`；staging：`/opt/github-actions-demo-staging` |
| `KEEP_IMAGES` | ❌ | 后端镜像保留份数（默认 prod 10 / staging 3） | `5` |
| `KEEP_RELEASES` | ❌ | 前端版本目录保留份数（默认 prod 10 / staging 3） | `5` |
| `BACKEND_PUBLIC_URL` | ❌ | 后端端到端探活地址；不配则只做本机探活 | `https://api.demo.example.com/` |
| `FRONTEND_PUBLIC_URL` | ❌ | 前端探活地址；不配则跳过前端健康检查 | `https://demo.example.com/` |

也可以用仓库里的 [setup.sh](setup.sh) 通过 gh CLI 批量写入：把 `SCOPE` 改成 `staging` 或 `production`、填入对应值后执行 `bash setup.sh`。

生成部署密钥（本地执行，私钥填进对应环境的 `SSH_PRIVATE_KEY`，公钥追加到该环境服务器 `~deploy/.ssh/authorized_keys`）：

```bash
ssh-keygen -t ed25519 -C "github-actions-deploy" -f deploy_key -N ""
cat deploy_key        # 整段作为 SSH_PRIVATE_KEY
cat deploy_key.pub    # 追加到服务器 authorized_keys
```

> `FRONTEND_PUBLIC_URL` 用 `http://` 时，若 nginx 配置了 80 跳 443，请直接填 `https://` 地址，
> 否则探活会拿到 301 而失败（`curl -f` 不跟随重定向）。
> 建议给 production 环境开启 `Required reviewers`，让生产发布需要人工确认。

## 分支与发布

```
feature/* ──► staging 分支 ──► 自动部署 staging ──► 验证通过 ──► 合入 main
                                                                   │
                                                    切 release/v1.2.3 ──► 自动部署 production
```

同一 commit 在 staging 上重跑会覆盖同一个 `staging-<sha7>` 版本，不会堆积版本目录。

`release/v*` 分支部署成功（打 tag 后）会被流水线自动合回 `main` 并删除远程 release 分支，不需要手动合并。

## 部署验证

1. Actions 页面：`Deploy Staging` / `Deploy Production` 的每个 job 末尾有摘要卡片（环境、版本、commit、探活地址、折叠日志）
2. 服务器上确认版本（把路径换成该环境的 `PROJECT_DIR`）：

```bash
cd /opt/github-actions-demo/backend && cat .deploy-state
docker ps --format '{{.Names}}\t{{.Image}}\t{{.Status}}'
ls -l /opt/github-actions-demo/current
```

3. 打开页面，底部「当前页面版本」应等于本次部署的版本号（staging 为 `staging-xxxxxxx`）；上方展示 `hello github actions`

## 回滚

手动触发 `Rollback`：

- `environment=staging|production` 决定用哪台服务器 + 哪套凭据
- `component=backend`，`target_tag` 留空 → 回到 `.deploy-state.previous`（上一健康版本）
- `target_tag=backend-v1.0.3` 或 `v1.0.3` → 切到指定版本（也可用于前滚）
- `component=frontend` 同理，按版本目录名切换软链接

也可以直接在服务器上执行（脚本支持单独运行）：

```bash
BACKEND_DIR=/opt/github-actions-demo/backend
PROJECT_DIR=$BACKEND_DIR bash remote-backend-rollback.sh          # 回上一版
PROJECT_DIR=$BACKEND_DIR TARGET_TAG=v1.0.3 bash remote-backend-rollback.sh

ROOT=/opt/github-actions-demo
RELEASES_DIR=$ROOT/releases CURRENT_LINK=$ROOT/current bash remote-frontend-rollback.sh
```

自动回滚只发生在「健康检查明确失败」的场景；构建失败、上传失败时没有可回滚的新版本，流水线直接失败。

## 演这个 demo 可以讲什么

- **环境隔离**：同一套工作流模板，靠 `environment:` 切换服务器与凭据；配置只存在于环境作用域，仓库级留空，配错立刻暴露
- **制品不可变 + 原子切换**：后端每次构建带版本 tag 的新镜像，前端每次解包到新目录再切软链接，无覆盖式发布
- **健康检查是发布的门禁**：探活通过才「激活」，否则自动回滚，线上不出现半坏状态
- **幂等与可观测**：版本号可从 workflow 输入/分支/自增号/SHA 推导，`.deploy-state` 记录当前版本与 commit，Job Summary 汇总结果和日志
- **CI 侧与服务器侧脚本分层**：CI 侧只管打包、上传、调用；服务器逻辑通过 `ssh bash -s` 传入，不落盘、不留版本漂移

## 常见问题

| 现象 | 原因与处理 |
| --- | --- |
| 「校验环境变量」提示未配置 `PROJECT_DIR` | 该 Environment 下没配 Variables，或 job 漏了 `environment:`（环境级配置不会自动继承） |
| `Permission denied (publickey)` | `SSH_PRIVATE_KEY` 不是完整私钥，或公钥未加到该环境服务器的 `authorized_keys` |
| `Host key verification failed` | `ssh-keyscan` 被墙/端口不对；确认该环境的 `SSH_PORT` 与 `SSH_HOST` 可达 |
| `permission denied while trying to connect to the Docker daemon` | 部署用户不在 `docker` 组，或未重新登录使组生效 |
| 前端 404 / 白屏 | `PROJECT_DIR` 与 nginx `root` 不一致（应为 `${PROJECT_DIR}/current`） |
| 前端探活失败但页面能打开 | `FRONTEND_PUBLIC_URL` 指向了 301/302 地址；`curl -f` 不跟随重定向，改填最终地址 |
| staging 部署却连到生产服务器 | 该 job 的 `environment:` 写错，或 Secrets 配到了仓库级（仓库级会兜底），按本文约定清零仓库级配置 |
| 后端容器反复重启 | 服务器 `docker compose logs backend` 查看；多为端口占用或依赖装不上 |
| 镜像/版本目录被清得太快 | 调大对应环境的 `KEEP_IMAGES` / `KEEP_RELEASES` 变量，无需改代码 |
| 本地 `pnpm install` 报 `Ignored build scripts: esbuild` | `pnpm-workspace.yaml` 里已声明允许 esbuild 执行安装脚本；若删掉该文件会复现，按提示 `pnpm approve-builds` 即可 |
