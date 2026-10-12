/**
 * 批量操作的提示文案：如实反映成功/失败条数。
 * 逐条请求时「部分成功」是常见结果，既不能报成整体成功，也不能报成整体失败（此前 Promise.all 快速失败会吞掉已删条目）。
 */
export function describeBatchResult(
  action: string,
  okCount: number,
  failedCount: number
): { type: 'success' | 'warning' | 'error'; text: string } {
  if (failedCount === 0) {
    return { type: 'success', text: `已${action} ${okCount} 个敏感词` }
  }
  if (okCount === 0) {
    return { type: 'error', text: `${failedCount} 个敏感词${action}失败` }
  }
  return { type: 'warning', text: `已${action} ${okCount} 个，${failedCount} 个失败，请重试` }
}
