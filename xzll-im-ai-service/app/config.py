"""集中配置：所有外部依赖（Mongo、Java、模型、Qdrant）都由环境变量注入。

设计约束（对应第12章开发方案 §4）：
- Chat 与 Embedding 是两类独立配置，不假定供应商、密钥或 URL 相同；
- 密钥只经环境注入，禁止写入代码或日志；
- 供应商未配置时，服务仍可启动并接受作业（执行阶段明确失败或走离线假模型），
  绝不用假模型冒充真实模型成功。
"""

from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=None, env_prefix="AI_", extra="ignore")

    # ---- 服务进程 ----
    service_name: str = "xzll-im-ai-service"

    # ---- AI Mongo（独立库，不读 IM 消息集合） ----
    mongo_uri: str = "mongodb://127.0.0.1:27017"
    mongo_db: str = "xzll_ai"

    # ---- Java 内部接口 ----
    java_base_url: str = "http://127.0.0.1:8085"
    # ch9 内部密钥（x-internal-key），与 Java 的 CH09_INTERNAL_KEY 同值
    internal_token: str = ""
    admin_query_key: str = ""   # E5：管理查询专用 key（空=拒绝，不 fail-open）
    # AI 服务专用密钥（x-ai-service-token），网关不注入；与 Java assistant.ai.service-token 同值
    service_token: str = ""

    # ---- Chat 模型（在线供应商，OpenAI 兼容协议） ----
    chat_provider: str = "fake"  # fake | openai_compat
    chat_base_url: str = ""      # 例：https://open.bigmodel.cn/api/paas/v4
    chat_api_key: str = ""
    chat_model: str = ""         # 例：glm-4.7
    chat_timeout_seconds: float = 60.0
    # 思考型模型（deepseek-flash/glm 等）的 reasoning token 计入 max_tokens 预算：
    # 实测 60 条群消息待办提取内部思考即需 ~5.5K tokens，1024 会以 finish_reason=length
    # 静默截断（HTTP 200 + 空 content），曾被误判为"供应商静默失败"。默认给足 8192。
    chat_max_output_tokens: int = 8192
    # 附加请求体（JSON env：AI_CHAT_EXTRA_BODY），逐键合并进 chat/completions payload。
    # V4.1 系列思考模式默认仅在无 tools 请求生效（官方 thinking_mode 文档：支持工具调用
    # 但需显式开启）——归属判断等任务对照实验显示开启后质量明显改善，生产配置
    # {"thinking":{"type":"enabled"}}。消费方：OpenAICompatChatModel。
    chat_extra_body_json: str = ""
    # 展示用时区偏移（小时，E-UX 引用人话化「M月D日」）：worker 容器多为 UTC，
    # 日期展示不跟随容器时区，按部署受众配置（默认东八）
    display_tz_offset_hours: int = 8
    qa_rerank_enabled: bool = False  # E1 重排接入主链开关（默认关闭=NullReranker 直通基线）

    # ---- Embedding 模型（与 Chat 完全独立；B 批启用） ----
    embedding_provider: str = "fake"  # fake | openai_compat
    embedding_base_url: str = ""
    embedding_api_key: str = ""
    embedding_model: str = ""
    embedding_dimensions: int = 1024

    # ---- Qdrant（B 批）：":memory:" 为测试内存模式 ----
    qdrant_url: str = ":memory:"
    qdrant_collection: str = "im_assistant_chunks"

    # ---- 作业执行限制（有限并发与预算，防止耗尽普通聊天资源） ----
    worker_count: int = 2
    lease_seconds: float = 30.0
    max_attempts: int = 3
    # 单次模型调用/整个任务的超时，在配置中固定（A 批实测后记录）。
    task_timeout_seconds: float = 120.0
    # 总结范围容量上界：超出明确报错，不静默截断。
    summary_max_messages: int = 500

    # ---- 回调 ----
    callback_max_retries: int = 5
    callback_retry_seconds: float = 5.0


@lru_cache
def get_settings() -> Settings:
    return Settings()
