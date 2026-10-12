"""真实供应商 live 单测（CH12-E 补验证项：真实模型调用记录）。

运行方式（key 只经环境注入，禁止写入本文件或任何报告）：

  eval/run-live.sh zhipu      # 从 model-profiles/zhipu.local.json 注入后跑 live 测试
  eval/run-live.sh deepseekv4

无 AI_CHAT_API_KEY 环境变量时整文件 skip——CI/离线环境零影响。
这些测试验证 OpenAICompatChatModel 的协议实装（choices/usage/SSE 增量解析）
对真实供应商成立；模型输出的「质量」仍属评测运行器+人工判定的范畴。
"""

from __future__ import annotations

import os

import pytest

from app.adapters.chat import ChatMessage, OpenAICompatChatModel

pytestmark = [
    pytest.mark.live,
    pytest.mark.skipif(
        not os.environ.get("AI_CHAT_API_KEY") or not os.environ.get("AI_CHAT_BASE_URL"),
        reason="需要 AI_CHAT_API_KEY/AI_CHAT_BASE_URL（eval/run-live.sh 注入），离线环境跳过",
    ),
]

MSGS = [
    ChatMessage(role="system", content="你是测试助手，回答保持一句话。"),
    ChatMessage(role="user", content="用一句话说明什么是幂等。"),
]


def _model():
    from app.adapters.anthropic_chat import AnthropicCompatChatModel

    if os.environ.get("AI_CHAT_PROVIDER") == "anthropic_compat":
        return AnthropicCompatChatModel(
            base_url=os.environ["AI_CHAT_BASE_URL"],
            api_key=os.environ["AI_CHAT_API_KEY"],
            model=os.environ.get("AI_CHAT_MODEL", "glm-5.3-flash"),
            timeout_seconds=60,
            max_output_tokens=1024,
        )
    return OpenAICompatChatModel(
        base_url=os.environ["AI_CHAT_BASE_URL"],
        api_key=os.environ["AI_CHAT_API_KEY"],
        model=os.environ.get("AI_CHAT_MODEL", "glm-5-turbo"),
        timeout_seconds=60,
        max_output_tokens=1024,  # DeepSeek 推理模型需要足够预算才有正文
    )


class TestLiveOpenAICompat:
    def test_complete_returns_text_and_usage(self):
        model = _model()
        completion = model.complete(MSGS)
        assert completion.text.strip(), "真实模型必须返回非空文本"
        assert completion.model, "响应必须回带模型标识"
        # 用量透传：供应商未返回记 None（不编造），返回则必须有值
        if completion.usage is not None:
            assert completion.usage.prompt_tokens and completion.usage.completion_tokens

    def test_stream_yields_incremental_text(self):
        model = _model()
        deltas = [d for d in model.stream(MSGS) if d]
        assert deltas, "流式必须产出增量"
        assert sum(len(d) for d in deltas) > 0
        assert len(deltas) >= 1

    def test_stream_content_concatenates_to_answer(self):
        model = _model()
        text = "".join(model.stream(MSGS))
        assert text.strip()
