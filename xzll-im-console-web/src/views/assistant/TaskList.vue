<template>
  <div class="assistant-tasks">
    <div class="page-head">
      <div>
        <h2 class="page-title">助手任务记录</h2>
        <div class="page-sub">点行看业务状态与脱敏执行轨迹 · 仅发起人可见结果</div>
      </div>
    </div>

    <el-card shadow="never" class="block-card">
      <div class="toolbar">
        <el-input v-model="taskIdQuery" placeholder="精确 task ID" style="width: 230px"
                  clearable @keyup.enter="openById">
          <template #prefix><el-icon><Search /></el-icon></template>
        </el-input>
        <el-button @click="openById">查询</el-button>
        <el-select v-model="statusFilter" placeholder="状态筛选" clearable
                   style="width: 150px" @change="load">
          <el-option value="SUCCEEDED" label="SUCCEEDED" />
          <el-option value="FAILED" label="FAILED" />
          <el-option value="RUNNING" label="RUNNING" />
          <el-option value="CANCELLED" label="CANCELLED" />
        </el-select>
        <el-button :icon="Refresh" @click="load">刷新</el-button>
      </div>

      <el-alert v-if="degraded" type="warning" :closable="false"
                title="任务查询依赖暂不可用（available=false），以下非空数据不展示" />
      <el-table v-else :data="tasks" size="default" stripe @row-click="openDetail"
                class="task-table" :header-cell-style="{ background: '#f7f9fc', color: '#303133', fontWeight: 600 }">
        <el-table-column prop="task_id" label="task ID" width="200">
          <template #default="{ row }"><span class="mono">{{ row.task_id }}</span></template>
        </el-table-column>
        <el-table-column prop="task_type" label="类型" width="140">
          <template #default="{ row }">
            <el-tag :type="typeTagType(row.task_type)" effect="plain" round>{{ typeLabel(row.task_type) }}</el-tag>
          </template>
        </el-table-column>
        <el-table-column prop="mode" label="入口" width="130">
          <template #default="{ row }">{{ row.mode === 'GROUP_PUBLIC' ? '群公开' : '个人' }}</template>
        </el-table-column>
        <el-table-column prop="status" label="状态" width="130">
          <template #default="{ row }">
            <el-tag :type="statusTagType(row.status)" effect="light" round>{{ statusLabel(row.status) }}</el-tag>
          </template>
        </el-table-column>
        <el-table-column label="用量" width="110">
          <template #default="{ row }">
            <el-tag v-if="row.usage?.completeness" :type="usageTagType(row.usage.completeness)"
                    effect="plain" size="small">{{ row.usage.completeness }}</el-tag>
            <span v-else>—</span>
          </template>
        </el-table-column>
        <el-table-column prop="model_name" label="模型" width="140" />
        <el-table-column label="创建时间" width="175">
          <template #default="{ row }">{{ ts(row.created_at) }}</template>
        </el-table-column>
        <el-table-column prop="error_msg" label="失败原因" show-overflow-tooltip />
      </el-table>
    </el-card>

    <!-- 详情抽屉：业务状态 + 执行轨迹（脱敏）；晚到响应不覆盖当前任务 -->
    <el-drawer v-model="drawerVisible" :title="`任务详情 ${activeTaskId}`" size="55%">
      <div v-if="detailLoading">加载中…</div>
      <template v-else>
        <el-descriptions :column="2" border size="small">
          <el-descriptions-item label="task ID"><span class="mono">{{ detail?.task_id }}</span></el-descriptions-item>
          <el-descriptions-item label="状态">
            <el-tag :type="statusTagType(detail?.status ?? '')" effect="light" round>{{ statusLabel(detail?.status ?? '') }}</el-tag>
          </el-descriptions-item>
          <el-descriptions-item label="类型 / 入口">{{ detail?.task_type }} / {{ detail?.mode }}</el-descriptions-item>
          <el-descriptions-item label="执行代次 / 尝试">{{ detail?.generation }} / {{ detail?.attempts }}</el-descriptions-item>
          <el-descriptions-item label="模型">{{ detail?.model_name || '—' }}</el-descriptions-item>
          <el-descriptions-item label="用量完整性">{{ detail?.usage?.completeness || '—' }}</el-descriptions-item>
          <el-descriptions-item label="创建">{{ ts(detail?.created_at) }}</el-descriptions-item>
          <el-descriptions-item label="更新">{{ ts(detail?.updated_at) }}</el-descriptions-item>
        </el-descriptions>
        <el-alert v-if="detail?.error_msg" type="error" :title="detail?.error_msg"
                  :description="detail?.error_code" style="margin-top: 12px" :closable="false" />

        <h4 class="trace-title">执行轨迹（脱敏步骤记录）</h4>
        <el-alert v-if="trace?.trace_status === 'missing'" type="info" :closable="false"
                  :title="trace?.note || '轨迹缺失'" />
        <el-timeline v-else-if="trace?.spans?.length" class="trace-timeline">
          <el-timeline-item v-for="span in trace!.spans" :key="span.name + span.duration_ms"
                            :type="span.status === 'ok' ? 'success' : 'warning'"
                            :timestamp="`${span.duration_ms ?? 0} ms`">
            <b>{{ span.name }}</b>
            <div class="mono trace-attrs">{{ safeAttrs(span.attrs) }}</div>
          </el-timeline-item>
        </el-timeline>
        <div class="hint">轨迹按 attempt 关联；不同重试/恢复不共用记录。轨迹缺失≠执行成功。</div>
      </template>
    </el-drawer>
  </div>
</template>

<script setup lang="ts">
import { onMounted, onUnmounted, ref } from 'vue'
import { Refresh, Search } from '@element-plus/icons-vue'
import {
  getAssistantTaskDetail, getAssistantTaskTrace, getAssistantTasks,
  type AssistantTask, type TraceSpan,
} from '../../api/assistantAdmin'

const tasks = ref<AssistantTask[]>([])
const degraded = ref(false)
const statusFilter = ref<string>('')
const taskIdQuery = ref('')
const drawerVisible = ref(false)
const detailLoading = ref(false)
const detail = ref<AssistantTask | null>(null)
const trace = ref<{ trace_status: string; spans: TraceSpan[]; note?: string } | null>(null)
// 竞态防护：仅接受当前打开任务的响应（快速切换时旧响应丢弃）
let activeSeq = 0

const ts = (ms?: number) => (ms ? new Date(ms).toLocaleString() : '—')
const safeAttrs = (attrs?: Record<string, unknown>) =>
  attrs ? JSON.stringify(attrs).slice(0, 160) : ''

const statusTagType = (s: string) =>
  s === 'SUCCEEDED' ? 'success' : s === 'FAILED' ? 'danger' : s === 'RUNNING' ? 'primary' : 'info'
const statusLabel = (s: string) =>
  s === 'SUCCEEDED' ? '成功' : s === 'FAILED' ? '失败' : s === 'RUNNING' ? '执行中' : s === 'CANCELLED' ? '已取消' : s
const typeTagType = (t: string) =>
  t === 'SUMMARY' ? 'primary' : t === 'QUESTION' ? 'success' : 'warning'
const typeLabel = (t: string) =>
  t === 'SUMMARY' ? '总结' : t === 'QUESTION' ? '问答' : t === 'EXTRACT_TODOS' ? '待办提取' : t
const usageTagType = (u: string) =>
  u === 'complete' ? 'success' : u === 'partial' ? 'warning' : 'info'

const load = async () => {
  const res = await getAssistantTasks({
    status: statusFilter.value || undefined, limit: 50,
  })
  degraded.value = res.data?.available === false
  tasks.value = degraded.value ? [] : (res.data?.tasks ?? [])
}

const openDetail = async (row: AssistantTask) => {
  const seq = ++activeSeq
  activeTaskId.value = row.task_id
  drawerVisible.value = true
  detailLoading.value = true
  detail.value = null
  trace.value = null
  const d = await getAssistantTaskDetail(row.task_id)
  const t = await getAssistantTaskTrace(row.task_id)
  if (seq !== activeSeq) return // 晚到响应丢弃
  detail.value = d.data
  trace.value = t.data
  detailLoading.value = false
}

const activeTaskId = ref('')
const openById = async () => {
  const id = taskIdQuery.value.trim()
  if (!id) return
  await openDetail({ task_id: id } as AssistantTask)
}

onMounted(load)
onUnmounted(() => { activeSeq++ }) // 离开页面终止在途响应的应用
</script>

<style scoped>
.assistant-tasks { max-width: 1280px; }
.page-head { margin-bottom: 16px; }
.page-title { margin: 0; font-size: 20px; font-weight: 600; color: #303133; }
.page-sub { color: #909399; font-size: 13px; margin-top: 4px; }
.block-card { border-radius: 12px; }
.toolbar { display: flex; gap: 8px; margin-bottom: 14px; }
.task-table { cursor: pointer; }
.mono { font-family: monospace; font-size: 12px; color: #606266; }
.hint { color: #909399; font-size: 12px; margin-top: 10px; }
.trace-title { margin: 18px 0 10px; color: #303133; }
.trace-timeline { padding-left: 4px; }
.trace-attrs { margin-top: 2px; word-break: break-all; }
</style>
