<template>
  <div class="assistant-evals">
    <div class="page-head">
      <div>
        <h2 class="page-title">评测结果</h2>
        <div class="page-sub">离线导入批次 · 只读 · 不触发任何模型调用</div>
      </div>
      <el-button :icon="Refresh" @click="load">刷新</el-button>
    </div>

    <div class="batch-grid">
      <div v-for="b in batches" :key="b.run_id" class="batch-card" @click="openBatch(b)">
        <div class="batch-run">
          <span class="mono">{{ b.run_id }}</span>
          <el-tag type="info" effect="plain" size="small" round>{{ b.summary.total }} 题</el-tag>
        </div>
        <div class="verdict-row">
          <div class="verdict pass"><b>{{ b.summary.pass }}</b><span>PASS</span></div>
          <div class="verdict partial"><b>{{ b.summary.partial }}</b><span>PARTIAL</span></div>
          <div class="verdict fail"><b>{{ b.summary.fail }}</b><span>FAIL</span></div>
          <div class="verdict"><b>{{ notJudged(b) }}</b><span>未判定</span></div>
        </div>
        <div class="batch-meta">导入者 {{ b.operator }} · {{ ts(b.imported_at_ms) }}</div>
      </div>
      <el-empty v-if="!batches.length" description="暂无已导入批次" style="grid-column: 1 / -1" />
    </div>
    <div class="hint">
      未判定（NOT_JUDGED）单独列出，不按零失败处理；批次经工件门禁校验后导入。
    </div>

    <el-drawer v-model="drawerVisible" :title="`评测批次 ${activeRun}`" size="60%">
      <el-table :data="items" size="small" stripe :header-cell-style="{ background: '#f7f9fc', fontWeight: 600 }">
        <el-table-column prop="case_id" label="题号" width="90" />
        <el-table-column prop="verdict" label="判定" width="110">
          <template #default="{ row }">
            <el-tag :type="row.verdict === 'PASS' ? 'success' : row.verdict === 'FAIL' ? 'danger' : 'warning'" round>
              {{ row.verdict }}
            </el-tag>
          </template>
        </el-table-column>
        <el-table-column prop="usage.completeness" label="用量" width="110" />
        <!-- 问题/答案按不可信文本处理：纯文本插值渲染（Vue 默认转义，无 v-html） -->
        <el-table-column prop="reason" label="判定理由" show-overflow-tooltip />
      </el-table>
    </el-drawer>
  </div>
</template>

<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { Refresh } from '@element-plus/icons-vue'
import {
  getAssistantEvaluationDetail, getAssistantEvaluations,
  type EvalBatch, type EvalItem,
} from '../../api/assistantAdmin'

const batches = ref<EvalBatch[]>([])
const items = ref<EvalItem[]>([])
const drawerVisible = ref(false)
const activeRun = ref('')
let activeSeq = 0

const ts = (ms?: number) => (ms ? new Date(ms).toLocaleString() : '—')
const notJudged = (b: EvalBatch) => {
  const judged = (b.summary.pass ?? 0) + (b.summary.partial ?? 0) + (b.summary.fail ?? 0)
  return Math.max(0, (b.summary.total ?? 0) - judged)
}

const load = async () => {
  const res = await getAssistantEvaluations()
  batches.value = res.data?.batches ?? []
}

const openBatch = async (row: EvalBatch) => {
  const seq = ++activeSeq
  activeRun.value = row.run_id
  drawerVisible.value = true
  items.value = []
  const res = await getAssistantEvaluationDetail(row.run_id)
  if (seq !== activeSeq) return
  items.value = res.data?.items ?? []
}

onMounted(load)
</script>

<style scoped>
.assistant-evals { max-width: 1280px; }
.page-head { display: flex; justify-content: space-between; align-items: flex-end; margin-bottom: 16px; }
.page-title { margin: 0; font-size: 20px; font-weight: 600; color: #303133; }
.page-sub { color: #909399; font-size: 13px; margin-top: 4px; }
.batch-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(320px, 1fr)); gap: 16px; }
.batch-card { border: 1px solid #ebeef5; border-radius: 12px; padding: 16px 18px; cursor: pointer;
  transition: box-shadow .15s, transform .15s; background: #fff; }
.batch-card:hover { box-shadow: 0 4px 16px rgba(0,0,0,.08); transform: translateY(-2px); }
.batch-run { display: flex; justify-content: space-between; align-items: center; margin-bottom: 12px; }
.verdict-row { display: flex; gap: 10px; }
.verdict { flex: 1; text-align: center; padding: 8px 0; border-radius: 8px; background: #f4f6fa;
  display: flex; flex-direction: column; }
.verdict b { font-size: 18px; color: #303133; }
.verdict span { font-size: 10px; color: #909399; margin-top: 2px; }
.verdict.pass { background: #f0f9eb; } .verdict.pass b { color: #67c23a; }
.verdict.partial { background: #fdf6ec; } .verdict.partial b { color: #e6a23c; }
.verdict.fail { background: #fef0f0; } .verdict.fail b { color: #f56c6c; }
.batch-meta { margin-top: 12px; font-size: 12px; color: #909399; }
.mono { font-family: monospace; font-size: 13px; color: #303133; font-weight: 600; }
.hint { color: #909399; font-size: 12px; margin-top: 12px; }
</style>
