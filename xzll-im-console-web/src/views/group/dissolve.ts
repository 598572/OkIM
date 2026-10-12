import { ElMessage, ElMessageBox } from 'element-plus'
import { dissolveGroup } from '@/api'

interface DissolvableGroup {
  groupId?: string
  groupName?: string
}

/**
 * 解散群的统一入口：列表与详情页共用同一套确认文案与后果说明，
 * 并采集可选的解散原因（接口与操作日志都记录该原因）。
 * 返回 true 表示解散成功；取消或失败均返回 false（失败原因由请求拦截器提示）。
 */
export async function confirmAndDissolveGroup(group: DissolvableGroup): Promise<boolean> {
  try {
    const { value } = await ElMessageBox.prompt(
      `确定要解散群「${group.groupName || group.groupId}」吗？解散后该群将停用，成员关系会标记为已解散。`,
      '解散群',
      {
        confirmButtonText: '确定解散',
        cancelButtonText: '取消',
        type: 'warning',
        inputPlaceholder: '解散原因（可选，最多 200 字，会记入操作日志）',
        // 原因走 query string，限长避免超长 URL 被容器拒绝（400）
        inputValidator: (value: string) => (value || '').length <= 200 || '解散原因最多 200 字'
      }
    )
    const reason = (value || '').trim()
    if (!group.groupId) {
      ElMessage.error('缺少群 ID，无法解散')
      return false
    }
    await dissolveGroup(group.groupId, reason || undefined)
    ElMessage.success('解散成功')
    return true
  } catch {
    // 取消（'cancel'/'close'）与接口失败都在此收敛：不提示成功即为失败
    return false
  }
}
