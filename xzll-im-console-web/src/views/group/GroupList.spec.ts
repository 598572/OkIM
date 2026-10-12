import { describe, it, expect, vi, beforeEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import ElementPlus from 'element-plus'

vi.mock('vue-router', () => ({
  useRouter: () => ({ push: vi.fn(), back: vi.fn() }),
  useRoute: () => ({ params: {}, meta: {} })
}))

vi.mock('@/api', () => ({
  pageGroupList: vi.fn(),
  getGroupDetail: vi.fn(),
  pageGroupMembers: vi.fn(),
  dissolveGroup: vi.fn()
}))

import { pageGroupList } from '@/api'
import GroupList from './GroupList.vue'

describe('GroupList', () => {
  beforeEach(() => {
    vi.mocked(pageGroupList).mockReset()
    vi.mocked(pageGroupList).mockResolvedValue({
      code: 1,
      msg: 'ok',
      data: {
        records: [
          { groupId: 'g1001', groupName: '技术交流群', ownerName: '张三', currentCount: 128, status: 1, statusDesc: '正常', createTime: '2026-08-01 10:00:00' },
          { groupId: 'g1002', groupName: '老友群', ownerName: '李四', currentCount: 5, status: 2, statusDesc: '已解散', createTime: '2026-07-01 10:00:00' }
        ],
        total: 2,
        size: 10,
        current: 1,
        pages: 1
      }
    } as any)
  })

  it('渲染群列表：群名/状态/成员数', async () => {
    const wrapper = mount(GroupList, { global: { plugins: [ElementPlus] } })
    await flushPromises()
    await wrapper.vm.$nextTick()

    const text = wrapper.text()
    expect(text).toContain('技术交流群')
    expect(text).toContain('老友群')
    expect(text).toContain('正常')
    expect(text).toContain('已解散')
    expect(text).toContain('128')
    expect(text).toContain('g1001')

    // 分页总数渲染
    expect(text).toContain('2')
    wrapper.unmount()
  })

  it('挂载时以默认分页参数请求一次', async () => {
    const wrapper = mount(GroupList, { global: { plugins: [ElementPlus] } })
    await flushPromises()

    expect(pageGroupList).toHaveBeenCalledTimes(1)
    const params = vi.mocked(pageGroupList).mock.calls[0]![0]!
    expect(params.current).toBe(1)
    expect(params.size).toBe(10)
    wrapper.unmount()
  })
})
