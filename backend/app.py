"""GitHub Actions 自动部署演示：最小 Python API。

接口：
  GET /api/hello  -> {"message": "hello github actions"}
  GET /healthz    -> {"status": "ok"}（部署流水线的健康检查用）

本地运行：
  uvicorn app:app --reload --port 8000
"""

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

app = FastAPI(title="github-actions-demo-api", version="1.0.0")

# 演示默认放开跨域；真实项目请收敛到前端域名
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["GET"],
    allow_headers=["*"],
)


@app.get("/api/hello")
def hello() -> dict[str, str]:
    """前端页面调用的唯一业务接口。"""
    return {"message": "hello github actions"}


@app.get("/healthz")
def healthz() -> dict[str, str]:
    """部署流水线的健康检查入口，只要求进程可响应。"""
    return {"status": "ok"}
