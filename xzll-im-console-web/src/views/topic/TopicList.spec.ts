import { describe, it, expect, vi, beforeEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import ElementPlus from 'element-plus'

vi.mock('vue-router', () => ({
  useRouter: () => ({ push: vi.fn(), back: vi.fn() }),
  useRoute: () => ({ params: {}, meta: {} })
}))

vi.mock('@/api', () => ({
  pageTopicList: vi.fn(),
  getTopicDetail: vi.fn(),
  updateTopicStatus: vi.fn()
}))

import { pageTopicList } from '@/api'
import TopicList from './TopicList.vue'

describe('TopicList', () => {
  beforeEach(() => {
    vi.mocked(pageTopicList).mockReset()
    vi.mocked(pageTopicList).mockResolvedValue({
      code: 1,
      msg: 'ok',
      data: {
        records: [
          { id: 1, title: '今日话题', description: '今日热门讨论', coverUrl: '', postCount: 66, status: 1, statusDesc: '上架', startDate: '2026-08-01', endDate: '2026-09-01', createdAt: '2026-08-01 10:00:00' },
          { id: 2, title: '已结束话题', description: '历史话题', coverUrl: 'https://example.com/cover.png', postCount: 3, status: 0, statusDesc: '下架', startDate: '2026-06-01', endDate: '2026-07-01', createdAt: '2026-06-01 10:00:00' }
        ],
        total: 2,
        size: 10,
        current: 1,
        pages: 1
      }
    } as any)
  })

  it('渲染话题列表：话题名/状态/帖子数', async () => {
    const wrapper = mount(TopicList, { global: { plugins: [ElementPlus] } })
    await flushPromises()
    await wrapper.vm.$nextTick()

    const text = wrapper.text()
    expect(text).toContain('今日话题')
    expect(text).toContain('已结束话题')
    expect(text).toContain('上架')
    expect(text).toContain('下架')
    expect(text).toContain('66')
    expect(text).toContain('3')
    wrapper.unmount()
  })

  it('挂载时以默认分页参数请求一次', async () => {
    const wrapper = mount(TopicList, { global: { plugins: [ElementPlus] } })
    await flushPromises()

    expect(pageTopicList).toHaveBeenCalledTimes(1)
    const params = vi.mocked(pageTopicList).mock.calls[0]![0]!
    expect(params.current).toBe(1)
    expect(params.size).toBe(10)
    wrapper.unmount()
  })
})
