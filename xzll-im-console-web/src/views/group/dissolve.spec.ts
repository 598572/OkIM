import { describe, it, expect, vi, beforeEach } from 'vitest'

vi.mock('element-plus', () => ({
  ElMessage: { success: vi.fn(), error: vi.fn() },
  ElMessageBox: { prompt: vi.fn() }
}))
vi.mock('@/api', () => ({ dissolveGroup: vi.fn() }))

import { ElMessage, ElMessageBox } from 'element-plus'
import { dissolveGroup } from '@/api'
import { confirmAndDissolveGroup } from './dissolve'

const group = { groupId: 'g1001', groupName: '技术交流群' }

describe('confirmAndDissolveGroup', () => {
  beforeEach(() => {
    vi.mocked(ElMessageBox.prompt).mockReset()
    vi.mocked(dissolveGroup).mockReset()
    vi.mocked(ElMessage.success).mockReset()
  })

  it('确认后带上解散原因调用接口，并提示成功', async () => {
    vi.mocked(ElMessageBox.prompt).mockResolvedValue({ value: '长期无人活跃', action: 'confirm' } as any)
    vi.mocked(dissolveGroup).mockResolvedValue({ code: 1, msg: 'ok', data: null } as any)

    await expect(confirmAndDissolveGroup(group)).resolves.toBe(true)
    expect(dissolveGroup).toHaveBeenCalledWith('g1001', '长期无人活跃')
    expect(ElMessage.success).toHaveBeenCalled()
  })

  it('原因留空时不传空串给接口', async () => {
    vi.mocked(ElMessageBox.prompt).mockResolvedValue({ value: '   ', action: 'confirm' } as any)
    vi.mocked(dissolveGroup).mockResolvedValue({ code: 1, msg: 'ok', data: null } as any)

    await confirmAndDissolveGroup(group)
    expect(dissolveGroup).toHaveBeenCalledWith('g1001', undefined)
  })

  it('取消时既不调接口也不提示成功', async () => {
    vi.mocked(ElMessageBox.prompt).mockRejectedValue('cancel')

    await expect(confirmAndDissolveGroup(group)).resolves.toBe(false)
    expect(dissolveGroup).not.toHaveBeenCalled()
    expect(ElMessage.success).not.toHaveBeenCalled()
  })

  it('接口失败时返回 false 且不吞掉为成功', async () => {
    vi.mocked(ElMessageBox.prompt).mockResolvedValue({ value: 'x', action: 'confirm' } as any)
    vi.mocked(dissolveGroup).mockRejectedValue(new Error('boom'))

    await expect(confirmAndDissolveGroup(group)).resolves.toBe(false)
    expect(ElMessage.success).not.toHaveBeenCalled()
  })
})
