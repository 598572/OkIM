# xzll-im-ai-service（第12章：IM 消息助手 AI 服务）

FastAPI + LangGraph 的独立 Python 服务。与 Java IM 的分工（开发方案 §4）：
Java 负责身份、业务任务、权限、原文与结果发布；本服务负责作业执行、模型调用与检索。

## 本地开发

```bash
uv sync --locked          # 安装并锁定依赖
uv run pytest -q          # 全量测试（mongomock 内存库，无需 Mongo）
uvicorn app.main:create_app --factory --port 8600    # API 进程
uv run python -m app.worker_main                     # worker 进程（分进程部署）
```

配置全部经环境变量注入（见 `.env.example`）；`AI_CHAT_PROVIDER=fake` 为离线确定性模型，
仅用于协议与故障验证，不得当作真实模型成功。

## 部署

见 `../xzll-im-server/docker-compose.ai.yml`（API 与 worker 分容器）。

## 目录

- `app/api/internal.py`：Java 提交/查询/取消/订阅事件（SSE）
- `app/flows/summary.py`：总结流程（fetch→segment→summarize→merge→finalize）
- `app/adapters/`：Chat 模型适配（fake / OpenAI 兼容）与 Java 取数客户端
- `app/worker/lease_worker.py`：租约抢占执行器 + 回调 outbox 投递
- `app/store/`：AI Mongo（库 `im_ai`，集合 `ai_jobs`/`ai_callback_outbox`）

## 许可

本项目采用《OkIM社区学习版许可协议》，免费用于非商业学习、教学、研究和实验；本许可覆盖内容的商业使用须事先取得作者书面授权。完整条款见LICENSE，第三方材料说明见OkIM仓库根目录NOTICE.md。
