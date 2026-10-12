// E5：助手管理查询 API（浏览器 → console → Python 内部查询；浏览器不持内部凭据）
import request from '../utils/request'

interface ApiResponse<T> {
  code: number
  msg: string
  data: T
}

export interface AssistantOverview {
  available: boolean
  error?: string
  window_hours?: number
  generated_at_ms?: number
  by_status?: Record<string, number>
  success_rate?: number | null
  python_job_duration_seconds?: { p50: number | null; p95: number | null; sample: number }
  usage_complete?: number
  usage?: { complete: number; partial: number; unknown: number }
}

export interface AssistantTask {
  task_id: string
  task_type: string
  mode: string
  status: string
  generation: number
  attempts: number
  model_name?: string
  usage?: { completeness?: string }
  error_code?: string
  error_msg?: string
  created_at?: number
  updated_at?: number
}

export interface TraceSpan {
  trace_id: string
  span_id: string
  parent_span_id: string | null
  name: string
  status: string
  duration_ms: number
  attrs?: Record<string, unknown>
  kind?: string
  run_id?: string
  attempt?: number
}

export interface EvalBatch {
  run_id: string
  imported_at_ms: number
  operator?: string
  summary: { pass: number; partial: number; fail: number; not_judged?: number; total: number }
}

export interface EvalItem {
  case_id: string
  verdict: string
  reason?: string
  usage?: { completeness?: string }
}

// 所有 task/message/run ID 一律按字符串传递（防长整数精度丢失）
export const getAssistantOverview = (hours = 24): Promise<ApiResponse<AssistantOverview>> =>
  request.get(`/admin/assistant/overview`, { params: { hours } })

export const getAssistantTasks = (params?: { status?: string; limit?: number }): Promise<ApiResponse<{ tasks: AssistantTask[]; available: boolean }>> =>
  request.get(`/admin/assistant/tasks`, { params })

export const getAssistantTaskDetail = (taskId: string): Promise<ApiResponse<AssistantTask>> =>
  request.get(`/admin/assistant/tasks/${taskId}`)

export const getAssistantTaskTrace = (taskId: string): Promise<ApiResponse<{ trace_status: string; spans: TraceSpan[]; note?: string }>> =>
  request.get(`/admin/assistant/tasks/${taskId}/trace`)

export const getAssistantEvaluations = (): Promise<ApiResponse<{ batches: EvalBatch[] }>> =>
  request.get(`/admin/assistant/evaluations`)

export const getAssistantEvaluationDetail = (runId: string, verdict?: string): Promise<ApiResponse<{ batch: EvalBatch; items: EvalItem[] }>> =>
  request.get(`/admin/assistant/evaluations/${runId}`, { params: { verdict } })
