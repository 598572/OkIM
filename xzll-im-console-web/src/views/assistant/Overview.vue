<template>
  <div class="assistant-overview">
    <div class="page-head">
      <div>
        <h2 class="page-title">助手运行概览</h2>
        <div class="page-sub">近 {{ hours }} 小时 · 真实运行任务的质量与耗时一览</div>
      </div>
      <div>
        <el-select v-model="hours" style="width: 140px" @change="load">
          <el-option :value="24" label="近24小时" />
          <el-option :value="72" label="近3天" />
          <el-option :value="168" label="近7天" />
        </el-select>
        <el-button style="margin-left: 8px" :icon="Refresh" @click="load">刷新</el-button>
      </div>
    </div>

    <!-- 加载失败（降级）与空数据使用不同状态 -->
    <el-alert v-if="data && data.available === false" type="warning" :closable="false"
              :title="`查询依赖暂不可用：${data.error || '未知原因'}`"
              description="运行概览来自助手服务内部查询，恢复后请刷新。" />
    <template v-else-if="data">
      <el-row :gutter="16">
        <el-col :span="6" v-for="card in statCards" :key="card.title">
          <div class="stat-card" :style="{ background: card.bg }">
            <div class="stat-icon"><el-icon :size="26"><component :is="card.icon" /></el-icon></div>
            <div class="stat-body">
              <div class="stat-value">{{ card.value }}</div>
              <div class="stat-title">{{ card.title }}</div>
              <div class="stat-hint">{{ card.hint }}</div>
            </div>
          </div>
        </el-col>
      </el-row>

      <el-card shadow="never" class="block-card">
        <template #header>
          <div class="card-header"><span>任务状态分布</span><span class="hint">取消/进行中不进成功率分母</span></div>
        </template>
        <div v-for="row in statusRows" :key="row.status" class="status-row">
          <el-tag :type="statusTagType(row.status)" effect="light" class="status-tag">{{ row.status }}</el-tag>
          <el-progress :percentage="row.pct" :color="statusColor(row.status)"
                       :stroke-width="14" class="status-bar" />
          <span class="status-count">{{ row.count }}</span>
        </div>
      </el-card>

      <div class="hint foot">
        统计范围近 {{ data?.window_hours }}h · 更新时间 {{ ts(data?.generated_at_ms) }} ·
        按业务 task ID 去重 · 用量 complete/partial/unknown 分开计数，不合并
      </div>
    </template>
    <el-skeleton v-else :rows="4" animated />
  </div>
</template>

<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { Refresh, DataLine, CircleCheck, Timer, Coin } from '@element-plus/icons-vue'
import { getAssistantOverview, type AssistantOverview } from '../../api/assistantAdmin'

const hours = ref(24)
const data = ref<AssistantOverview | null>(null)

const totalTasks = computed(() =>
  Object.values(data.value?.by_status ?? {}).reduce((a, b) => a + b, 0))
const successRatePct = computed(() =>
  data.value?.success_rate == null ? 0 : Math.round(data.value.success_rate * 10000) / 100)
const p50 = computed(() => data.value?.python_job_duration_seconds?.p50 ?? 0)
const statusRows = computed(() => {
  const entries = Object.entries(data.value?.by_status ?? {})
  // P1-5d（复核）：按各状态占总任务数的比例归一化——此前按最大状态数归一化，
  // 百分比不是各状态占总任务的比例
  const total = Math.max(1, totalTasks.value)
  return entries
    .map(([status, count]) => ({
      status,
      count,
      pct: Math.round((count / total) * 100),
    }))
    .sort((a, b) => b.count - a.count)
})
const statCards = computed(() => [
  { title: '任务总数', value: totalTasks.value, hint: '按业务 task ID 去重', icon: DataLine, bg: 'linear-gradient(135deg,#e8f3ff,#f5f9ff)' },
  { title: '执行成功率', value: `${successRatePct.value}%`, hint: 'SUCCEEDED / (SUCCEEDED + FAILED)', icon: CircleCheck, bg: 'linear-gradient(135deg,#e9f9ef,#f4fcf7)' },
  { title: 'Python 作业耗时 P50', value: `${p50.value}s`, hint: `P95 = ${data.value?.python_job_duration_seconds?.p95 ?? '—'}s · 样本 ${data.value?.python_job_duration_seconds?.sample ?? 0} · 口径=作业创建到终态（非端到端）`, icon: Timer, bg: 'linear-gradient(135deg,#fff7e8,#fffdf6)' },
  { title: '用量完整任务数', value: data.value?.usage?.complete ?? data.value?.usage_complete ?? 0, hint: `partial ${data.value?.usage?.partial ?? 0} · unknown ${data.value?.usage?.unknown ?? 0}`, icon: Coin, bg: 'linear-gradient(135deg,#f3eeff,#faf8ff)' },
])
const statusTagType = (s: string) =>
  s === 'SUCCEEDED' ? 'success' : s === 'FAILED' ? 'danger' : s === 'RUNNING' ? 'primary' : 'info'
const statusColor = (s: string) =>
  s === 'SUCCEEDED' ? '#67c23a' : s === 'FAILED' ? '#f56c6c' : s === 'RUNNING' ? '#409eff' : '#909399'
const ts = (ms?: number) => (ms ? new Date(ms).toLocaleString() : '—')

const load = async () => {
  data.value = null
  const res = await getAssistantOverview(hours.value)
  data.value = res.data
}
onMounted(load)
</script>

<style scoped>
.assistant-overview { max-width: 1280px; }
.page-head { display: flex; justify-content: space-between; align-items: flex-end; margin-bottom: 16px; }
.page-title { margin: 0; font-size: 20px; font-weight: 600; color: #303133; }
.page-sub { color: #909399; font-size: 13px; margin-top: 4px; }
.stat-card { display: flex; align-items: center; gap: 14px; padding: 18px 20px; border-radius: 12px; border: 1px solid #ebeef5; }
.stat-icon { width: 52px; height: 52px; border-radius: 12px; background: #fff; display: flex; align-items: center; justify-content: center; color: #409eff; box-shadow: 0 2px 8px rgba(64,158,255,.12); }
.stat-value { font-size: 24px; font-weight: 700; color: #303133; line-height: 1.2; }
.stat-title { font-size: 13px; color: #606266; margin-top: 2px; }
.stat-hint { font-size: 11px; color: #a8abb2; margin-top: 2px; }
.block-card { margin-top: 16px; border-radius: 12px; }
.card-header { display: flex; justify-content: space-between; align-items: center; }
.status-row { display: flex; align-items: center; gap: 12px; padding: 6px 0; }
.status-tag { width: 110px; justify-content: center; }
.status-bar { flex: 1; }
.status-count { width: 40px; text-align: right; font-weight: 600; color: #303133; }
.hint { color: #909399; font-size: 12px; }
.foot { margin-top: 12px; }
</style>
