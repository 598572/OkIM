"""REWORK round-2：F05~F09 修复的正式回归测试。

来源：Codex 独立验收反例（baseline/python_flow_counterexamples.py、
python_worker_counterexamples.py）反转为断言正确行为——反例脚本保留原件，
修复后它们会失败，本文件是等价的正式覆盖。
"""

from __future__ import annotations

import json
import time
from unittest.mock import patch

import httpx
import pytest

from app.adapters.chat import (ChatCompletion, ChatMessage, OpenAICompatChatModel,
                               ToolCallRequest, UsageTrackingChatModel)
from app.flows.base import Deadline, FlowError
from app.flows.qa import QaContext, run_qa_flow, _dispatch_tool

ns = pytest.importorskip("tests.test_native_tools") if False else None
# 复用 test_native_tools 的假对象（与验收反例脚本同一方式）
import runpy  # noqa: E402
from pathlib import Path  # noqa: E402

_ns = runpy.run_path(str(Path(__file__).parent / "test_native_tools.py"))
_ctx, _Java, _Events, _C = (_ns[k] for k in ('_ctx', '_RecordingJava', '_Events', '_completion'))


class Model:
    def __init__(self, fn):
        self.fn, self.n, self.seen = fn, 0, []

    def complete(self, messages, tools=None, stop_check=None):
        self.n += 1
        self.seen.append(list(messages))
        return self.fn(self.n)


def run(model, java=None, events=None):
    events = events or _Events()
    j = java or _Java()
    ctx = _ctx(model, j, events)
    try:
        return run_qa_flow(task_id='t-1', request={'question': '预算'}, ctx=ctx), j, model
    except FlowError as exc:
        return {'error': exc.code}, j, model


def _calls(n):
    return [ToolCallRequest(f'c{i}', 'search_messages', {'keyword': f'预算{i}'})
            for i in range(n)]


class TestF06ToolIdCorrespondence:
    def test_three_calls_all_ids_back_with_limit_error(self):
        m = Model(lambda n: _C(tool_calls=_calls(3)) if n == 1 else _C('资料不足'))
        r, _, m = run(m)
        second = m.seen[1]
        requested = [c.id for msg in second for c in msg.tool_calls or []]
        returned = {msg.tool_call_id: msg.content for msg in second if msg.role == 'tool'}
        assert requested == ['c0', 'c1', 'c2']
        assert set(returned) == {'c0', 'c1', 'c2'}, "全部调用 ID 都有对应结果"
        assert '上限' in returned['c2'], "超限调用回传明确的未执行错误"

    def test_round_limit_does_not_hang(self):
        m = Model(lambda n: _C(tool_calls=_calls(2)) if n <= 4 else _C('资料不足'))
        r, _, _ = run(m)
        assert r['tool_rounds'] <= 3
        assert r['answer']


class TestF05Gate:
    def test_cancel_during_model_stops_tool_execution(self):
        events = _Events()

        def cancel_during_model(n):
            events.cancelled = True
            return _C(tool_calls=_calls(2))

        r, j, _ = run(Model(cancel_during_model), events=events)
        assert r['error'] == 'CANCELLED'
        assert j.search_calls == ['预算'], "取消后不得执行工具（首轮检索 1 次合法）"

    def test_expired_deadline_rejects_final_answer(self):
        saved = {}

        def setup(ctx):
            ctx.deadline = Deadline(120)
            saved['ctx'] = ctx

        def expire_then_answer(n):
            saved['ctx'].deadline.deadline = time.monotonic() - 1
            return _C('超时后的答案')

        events = _Events()
        ctx = _ctx(Model(expire_then_answer), _Java(), events)
        setup(ctx)
        with pytest.raises(FlowError) as exc:
            run_qa_flow(task_id='t-1', request={'question': '预算'}, ctx=ctx)
        assert exc.value.code == 'TASK_TIMEOUT'


class TestF07SourceConsistency:
    def test_model_context_matches_sources(self):
        class ContextJava(_Java):
            def __init__(self):
                super().__init__()
                self.context_calls = []

            def read_message_context(self, task_id, msg_id, before=3, after=3):
                self.context_calls.append((msg_id, before, after))
                return {'target': {'msgId': '100', 'msgContent': 'target'},
                        'neighbors': [{'msgId': str(i), 'msgContent': 'neighbor'}
                                      for i in range(101, 121)]}  # 21 条（超预算）

        j = ContextJava()
        call = ToolCallRequest('ctx', 'read_message_context',
                               {'msgId': '100', 'before': 10, 'after': 10})
        m = Model(lambda n: _C(tool_calls=[call]) if n == 1
                  else _C('证据在最后一条 [msg:120]'))
        r, _, m = run(m, j)
        tool_msg = json.loads(next(x.content for x in m.seen[1] if x.role == 'tool'))
        shown_ids = [x['msgId'] for x in tool_msg.get('neighbors') or []]
        assert '120' not in shown_ids, "发给模型的工具结果必须与获准来源一致（超预算不发送）"
        assert set(shown_ids) <= set(r['sources']), "模型可见来源 ⊆ sources"
        cited = [c['msgId'] for c in r['citations']]
        assert all(c in r['sources'] for c in cited), "引用 ⊆ sources"
        assert '120' not in cited


class TestF08WindowParams:
    def _dispatch(self, args):
        ctx = _ctx(None, _Java(), _Events())
        return json.loads(_dispatch_tool(ctx, ToolCallRequest('c', 'read_message_context', args)))

    def test_negative_rejected(self):
        assert 'error' in self._dispatch({'msgId': '100', 'before': -1})

    def test_non_int_rejected(self):
        assert 'error' in self._dispatch({'msgId': '100', 'before': 'bogus'})

    def test_legal_zero_preserved(self):
        class ZeroJava(_Java):
            def __init__(self):
                super().__init__()
                self.calls = []

            def read_message_context(self, task_id, msg_id, before=3, after=3):
                self.calls.append((before, after))
                return {'target': None, 'neighbors': []}

        j = ZeroJava()
        ctx = _ctx(None, j, _Events())
        out = json.loads(_dispatch_tool(ctx, ToolCallRequest(
            'c', 'read_message_context', {'msgId': '100', 'before': 0, 'after': 0})))
        assert 'error' not in out
        assert j.calls == [(0, 0)], "合法零窗口必须保留（不得改写为缺省 3）"

    def test_default_three(self):
        class DefJava(_Java):
            def __init__(self):
                super().__init__()
                self.calls = []

            def read_message_context(self, task_id, msg_id, before=3, after=3):
                self.calls.append((before, after))
                return {'target': None, 'neighbors': []}

        j = DefJava()
        ctx = _ctx(None, j, _Events())
        json.loads(_dispatch_tool(ctx, ToolCallRequest('c', 'read_message_context',
                                                       {'msgId': '100'})))
        assert j.calls == [(3, 3)], "缺省=3"


class TestF09RetryUsageAccumulated:
    def test_retry_usage_summed_not_dropped(self):
        count = [0]

        def handler(request):
            count[0] += 1
            return httpx.Response(200, json={'choices': [{
                'message': {'content': '' if count[0] == 1 else 'answer'}}],
                'usage': {'prompt_tokens': 10, 'completion_tokens': 5,
                          'total_tokens': 15}})

        m = OpenAICompatChatModel(base_url='http://fake', api_key='fake', model='fake')
        m._client = httpx.Client(transport=httpx.MockTransport(handler))
        t = UsageTrackingChatModel(inner=m)
        with patch('app.adapters.chat.time.sleep'):
            t.complete([ChatMessage(role='user', content='q')])
        assert count[0] == 2
        usage = t.task_usage()
        assert usage['total_tokens'] == 30, "重试中两次响应的 usage 都累计（15+15）"
        assert usage['calls_with_usage'] == 1  # 一次 complete 调用
        assert usage['completeness'] == 'complete'


# ============================================================ F05 worker 门禁

def _repo():
    import mongomock

    from app.store.job_repository import JobRepository
    from app.store.mongo import create_database
    r = JobRepository(create_database(mongomock.MongoClient(), 'review'))
    r.submit(task_id='review-t', task_type='QUESTION', mode='PRIVATE',
             request={'question': '预算', 'grantId': 'g'})
    return r


class _Store:
    def search(self, **kw):
        return []


class _Embedding:
    def embed(self, texts):
        return [[0.0]]


class TestF05WorkerGate:
    def test_deadline_expired_not_committed_succeeded(self):
        from app.config import Settings
        from app.worker.lease_worker import LeaseWorker

        repo = _repo()
        deadline = Deadline(120)

        class ExpiringModel:
            def name(self):
                return 'offline'

            def complete(self, messages, tools=None, stop_check=None):
                deadline.deadline = time.monotonic() - 1  # 模型期间超时
                return _C('超时后不得成功')

        w = LeaseWorker(repo=repo, model=ExpiringModel(), java=_Java(),
                        settings=Settings(), qa_store=_Store(),
                        qa_embedding=_Embedding())
        with patch('app.worker.lease_worker.Deadline', return_value=deadline):
            w.run_one()
        doc = repo.get('review-t')
        assert doc['status'] != 'SUCCEEDED', "超时不得以 SUCCEEDED 提交"
        assert doc['status'] == 'FAILED'

    def test_lease_taken_over_old_worker_stops(self):
        from app.config import Settings
        from app.adapters.chat import ToolCallRequest as TC
        from app.worker.lease_worker import LeaseWorker

        repo = _repo()

        class TakeoverModel:
            def __init__(self):
                self.n = 0

            def name(self):
                return 'offline'

            def complete(self, messages, tools=None, stop_check=None):
                self.n += 1
                if self.n == 1:
                    repo.jobs.update_one({'_id': 'review-t'},
                                         {'$set': {'lease.expires_at_ms': 0}})
                    repo.claim_next(worker_id='replacement', lease_seconds=30,
                                    max_attempts=3)
                    return _C(tool_calls=[TC('id', 'search_messages',
                                             {'keyword': '旧代次工具'})])
                return _C('旧代次回答')

        j, m = _Java(), TakeoverModel()
        w = LeaseWorker(repo=repo, model=m, java=j, settings=Settings(),
                        worker_id='original', qa_store=_Store(),
                        qa_embedding=_Embedding())
        w.run_one()
        assert j.search_calls == ['预算'], "租约接管后旧 worker 不得继续工具查询"
        assert m.n == 1, "接管后不得进入下一轮模型调用"
        assert repo.get('review-t')['lease']['owner'] == 'replacement'
