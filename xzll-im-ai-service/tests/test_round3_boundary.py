"""REWORK round-3：F05/F07/F09 剩余边界修复的正式回归测试。

来源：Codex round-2 独立验收反例（independent/ch12_r2_python_review.py）反转为
正确行为断言——反例脚本保留原件，修复后它会失败；本文件是等价的正式覆盖。
"""

from __future__ import annotations

import json
import time
from unittest.mock import patch

import httpx
import pytest

from app.adapters.anthropic_chat import AnthropicCompatChatModel
from app.adapters.chat import (ChatMessage, OpenAICompatChatModel,
                               ToolCallRequest, UsageTrackingChatModel)
from app.flows.base import Deadline
from app.adapters.chat import ChatCompletion

import runpy  # noqa: E402
from pathlib import Path  # noqa: E402

# 复用既有脚手架（与验收反例同一方式）
_ns2 = runpy.run_path(str(Path(__file__).parent / "test_round2_gates.py"))
_ns = runpy.run_path(str(Path(__file__).parent / "test_native_tools.py"))
_repo_factory, _Java, _Store, _Embedding, _C = (
    _ns2[k] for k in ('_repo', '_Java', '_Store', '_Embedding', '_C'))
_RecordingJava, _Events, _ctx, _completion = (
    _ns[k] for k in ('_RecordingJava', '_Events', '_ctx', '_completion'))
from app.flows.qa import run_qa_flow  # noqa: E402
from app.config import Settings  # noqa: E402
from app.worker.lease_worker import LeaseWorker  # noqa: E402


def _run_flow(model, java=None, events=None):
    events = events or _Events()

    def _fn(_n):
        return model  # 占位（不直接用）

    ctx = _ctx(model, java or _RecordingJava(), events)
    try:
        return run_qa_flow(task_id='t-1', request={'question': '预算'}, ctx=ctx), events
    finally:
        pass


class _ScriptModel:
    """预置响应脚本：第 n 次调用返回 script[n-1]；记录每次收到的消息。"""

    def __init__(self, script):
        self.script = list(script)
        self.n = 0
        self.seen = []

    def complete(self, messages, tools=None, stop_check=None):
        self.n += 1
        self.seen.append(list(messages))
        return self.script.pop(0)

    def name(self):
        return 'script'


# ============================================================ F07 完整获准集合

class TestF07CompleteAllowedSet:
    def test_existing_source_target_kept_in_context_result(self):
        """已检索到的 msg 100 再补查上下文：target 不得被过滤成 null。"""
        class _SourceJava(_RecordingJava):
            def keyword_search(self, task_id, keyword, limit):
                self.search_calls.append(keyword)
                return [{'msgId': '100', 'msgContent': '已检索目标', 'msgCreateTime': 1}]

            def read_messages_batch(self, task_id, msg_ids):
                return [{'msgId': '100', 'msgContent': '已检索目标', 'msgCreateTime': 1}]

            def read_message_context(self, task_id, msg_id, before=3, after=3):
                return {'target': {'msgId': '100', 'msgContent': '已检索目标',
                                   'msgCreateTime': 1},
                        'neighbors': [{'msgId': '101', 'msgContent': '新邻居',
                                       'msgCreateTime': 2}]}

        call = ToolCallRequest('ctx', 'read_message_context', {'msgId': '100'})
        model = _ScriptModel([
            _completion(tool_calls=[call]),
            _completion('答案 [msg:100] [msg:101]'),
        ])
        events = _Events()
        ctx = _ctx(model, _SourceJava(), events)
        result = run_qa_flow(task_id='t-1', request={'question': '预算'}, ctx=ctx)

        tool_payload = json.loads(next(
            msg.content for msg in model.seen[1] if msg.role == 'tool'))
        assert tool_payload['target'] is not None, "来源已在获准集合里 ≠ 来源不可用"
        assert tool_payload['target']['msgId'] == '100'
        assert '100' in result['sources'] and '101' in result['sources']

    def test_unverifiable_citation_still_rejected(self):
        """引用防线保持：模型编造未经检索/工具返回的 msgId 不得进入最终引用——
        完整集合不绕过引用核对（"来源已失效仍要拒绝"的 Python 侧体现）。"""
        model = _ScriptModel([_completion('答案引用了不存在来源 [msg:999]')])
        ctx = _ctx(model, _RecordingJava(), _Events())
        result = run_qa_flow(task_id='t-1', request={'question': '预算'}, ctx=ctx)
        assert result['sources'] == [], "无检索结果时没有任何获准来源"
        assert result['citations'] == [], "编造引用不得进入最终结果"

    def test_tool_returned_target_is_registered_and_citable(self):
        """Java 授权返回的消息（桩语义=边界内合法）登记进来源后可被引用。"""
        call = ToolCallRequest('ctx', 'read_message_context', {'msgId': '999'})
        model = _ScriptModel([
            _completion(tool_calls=[call]),
            _completion('答案 [msg:999]'),
        ])
        ctx = _ctx(model, _RecordingJava(), _Events())
        result = run_qa_flow(task_id='t-1', request={'question': '预算'}, ctx=ctx)
        assert '999' in result['sources'], "Java 返回的消息登记进获准来源"
        assert result['citations'], "登记后的来源可被引用"


# ============================================================ F09 usage 完整度

def _provider_handler(provider, known):
    n = [0]

    def handler(request):
        i = n[0]
        n[0] += 1
        if provider == 'openai':
            body = {'choices': [{'message': {'content': '' if i == 0 else 'answer'}}]}
            usage = {'prompt_tokens': 10, 'completion_tokens': 5, 'total_tokens': 15}
        else:
            body = {'content': [] if i == 0 else [{'type': 'text', 'text': 'answer'}],
                    'stop_reason': 'end_turn'}
            usage = {'input_tokens': 10, 'output_tokens': 5}
        if known[i]:
            body['usage'] = usage
        return httpx.Response(200, json=body)

    return handler


class TestF09UsageCompleteness:
    @pytest.mark.parametrize('provider', ['openai', 'anthropic'])
    @pytest.mark.parametrize('known,completeness,total', [
        ((True, True), 'complete', 30),
        ((False, True), 'partial', 15),
        ((True, False), 'partial', 15),
        ((False, False), 'unknown', None),
    ])
    def test_retry_usage_completeness(self, provider, known, completeness, total):
        cls = OpenAICompatChatModel if provider == 'openai' else AnthropicCompatChatModel
        model = cls(base_url='http://offline', api_key='offline', model='offline')
        model._client = httpx.Client(
            transport=httpx.MockTransport(_provider_handler(provider, known)))
        tracked = UsageTrackingChatModel(inner=model)
        with patch('app.adapters.chat.time.sleep'), \
             patch('app.adapters.anthropic_chat.time.sleep'):
            tracked.complete([ChatMessage(role='user', content='q')])
        usage = tracked.task_usage()
        assert usage['completeness'] == completeness, \
            f"{provider} known={known}: 缺失尝试必须体现在完整度里"
        if total is not None:
            assert usage['total_tokens'] == total
        else:
            assert 'total_tokens' not in usage, "全缺时不得给出任何用量数值"


# ============================================================ F05 适配器重试 + 提交前 deadline

class TestF05StopRetryAndCommit:
    @pytest.mark.parametrize('provider', ['openai', 'anthropic'])
    def test_cancelled_during_first_response_blocks_http_retry(self, provider):
        """首次空响应期间任务取消：适配器不得发出第二次 HTTP。"""
        repo = _repo_factory()
        http_calls = [0]

        def handler(request):
            http_calls[0] += 1
            if http_calls[0] == 1:
                repo.cancel('review-t')
            if provider == 'openai':
                body = {'choices': [{'message': {
                    'content': '' if http_calls[0] == 1 else 'answer'}}]}
            else:
                body = {'content': [] if http_calls[0] == 1
                        else [{'type': 'text', 'text': 'answer'}],
                        'stop_reason': 'end_turn'}
            return httpx.Response(200, json=body)

        cls = OpenAICompatChatModel if provider == 'openai' else AnthropicCompatChatModel
        model = cls(base_url='http://offline', api_key='offline', model='offline')
        model._client = httpx.Client(transport=httpx.MockTransport(handler))
        worker = LeaseWorker(repo=repo, model=model, java=_Java(), settings=Settings(),
                             qa_store=_Store(), qa_embedding=_Embedding())
        with patch('app.adapters.chat.time.sleep'), \
             patch('app.adapters.anthropic_chat.time.sleep'):
            worker.run_one()
        assert http_calls[0] == 1, "取消后适配器内部的后续 HTTP 重试必须被阻止"
        assert repo.get('review-t')['status'] == 'CANCELLED'

    def test_deadline_expired_during_result_write_commits_failed(self):
        """结果事件持久化后、终态提交前 deadline 到期：不得以 SUCCEEDED 提交。"""
        repo = _repo_factory()
        deadline = Deadline(120)

        class Model:
            def name(self):
                return 'offline'

            def complete(self, messages, tools=None, stop_check=None):
                return _C('正常答案')

        original_append = repo.append_event

        def append_and_expire(*args, **kwargs):
            result = original_append(*args, **kwargs)
            if kwargs['event']['type'] == 'result':
                deadline.deadline = time.monotonic() - 1
            return result

        repo.append_event = append_and_expire
        worker = LeaseWorker(repo=repo, model=Model(), java=_Java(), settings=Settings(),
                             qa_store=_Store(), qa_embedding=_Embedding())
        with patch('app.worker.lease_worker.Deadline', return_value=deadline):
            worker.run_one()
        assert repo.get('review-t')['status'] == 'FAILED', "超时的任务不得提交 SUCCEEDED"

    @pytest.mark.parametrize('provider', ['openai', 'anthropic'])
    @pytest.mark.parametrize('mode', ['complete', 'stream'])
    def test_stop_check_blocks_retry_at_adapter_level(self, provider, mode):
        """适配器级（round-4）：stop_check 在每次真正发请求前复核——
        ①请求前已停止：一次 HTTP 都不发；②退避等待期间才停止：不重发。"""
        calls = [0]

        def handler(request):
            calls[0] += 1
            if provider == 'openai':
                if mode == 'complete':
                    body = {'choices': [{'message': {'content': ''}}]}
                    return httpx.Response(200, json=body)
                event = {'choices': [{'delta': {'content': 'a'}}]}
                payload = ('data: ' + json.dumps(event) + '\n\n').encode() if calls[0] > 1 else b''
                return httpx.Response(200, content=payload,
                                      headers={'content-type': 'text/event-stream'})
            if mode == 'complete':
                body = {'content': [], 'stop_reason': 'end_turn'}
                return httpx.Response(200, json=body)
            event = {'type': 'content_block_delta',
                     'delta': {'type': 'text_delta', 'text': 'a'}}
            payload = ('data: ' + json.dumps(event) + '\n\n').encode() if calls[0] > 1 else b''
            return httpx.Response(200, content=payload,
                                  headers={'content-type': 'text/event-stream'})

        cls = OpenAICompatChatModel if provider == 'openai' else AnthropicCompatChatModel
        model = cls(base_url='http://offline', api_key='offline', model='offline')
        model._client = httpx.Client(transport=httpx.MockTransport(handler))
        with patch('app.adapters.chat.time.sleep'), \
             patch('app.adapters.anthropic_chat.time.sleep'):
            with pytest.raises(Exception):
                if mode == 'complete':
                    model.complete([ChatMessage(role='user', content='q')],
                                   stop_check=lambda: True)
                else:
                    list(model.stream([ChatMessage(role='user', content='q')],
                                      stop_check=lambda: True))
        assert calls[0] == 0, f"{provider}/{mode}: 请求前已停止不得发出任何 HTTP"

        # 退避等待期间才停止：首次请求正常发出，重试被拦（round-4 前会重发）
        calls[0] = 0
        stopped = [False]

        def stop_after_first():
            return stopped[0]

        def slow_sleep(_):
            stopped[0] = True  # 模拟退避等待期间任务被取消/超时/接管

        with patch('app.adapters.chat.time.sleep', side_effect=slow_sleep), \
             patch('app.adapters.anthropic_chat.time.sleep', side_effect=slow_sleep):
            with pytest.raises(Exception):
                if mode == 'complete':
                    model.complete([ChatMessage(role='user', content='q')],
                                   stop_check=stop_after_first)
                else:
                    list(model.stream([ChatMessage(role='user', content='q')],
                                      stop_check=stop_after_first))
        assert calls[0] == 1, f"{provider}/{mode}: 退避期间停止必须拦住重发"


# ============================================================ F-extra_body（官方文档对齐）

class TestExtraBody:
    def test_extra_body_merged_into_payload(self):
        """V4.1 思考模式官方用法：thinking 参数逐键合并进 payload（带 tools 请求需显式开启）。"""
        import json as _json
        seen = {}

        def handler(request):
            seen["body"] = _json.loads(request.content)
            return httpx.Response(200, json={"choices": [{
                "message": {"role": "assistant", "content": "ok"},
                "finish_reason": "stop"}]})

        model = OpenAICompatChatModel(base_url="http://fake", api_key="k", model="test",
                                      extra_body={"thinking": {"type": "enabled"}})
        model._client = httpx.Client(transport=httpx.MockTransport(handler))
        model.complete([ChatMessage(role="user", content="q")])
        assert seen["body"]["thinking"] == {"type": "enabled"}, "extra_body 合并进 payload"
        assert seen["body"]["messages"], "原有字段不受影响"

    def test_build_chat_model_parses_extra_body_json(self):
        from app.config import Settings
        from app.adapters.chat import build_chat_model
        s = Settings(chat_provider="openai_compat", chat_base_url="http://x",
                     chat_api_key="k", chat_model="m",
                     chat_extra_body_json='{"thinking": {"type": "enabled"}}')
        model = build_chat_model(s)
        assert model.extra_body == {"thinking": {"type": "enabled"}}

    def test_build_chat_model_rejects_bad_json(self):
        import pytest as _pytest
        from app.config import Settings
        from app.adapters.chat import build_chat_model, ChatModelError
        s = Settings(chat_provider="openai_compat", chat_base_url="http://x",
                     chat_api_key="k", chat_model="m", chat_extra_body_json="{bad")
        with _pytest.raises(ChatModelError):
            build_chat_model(s)
