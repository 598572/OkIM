import { KeepAlive, defineComponent, h } from 'vue'
import { flushPromises, mount } from '@vue/test-utils'
import ElementPlus from 'element-plus'
import { beforeEach, describe, expect, it, vi } from 'vitest'

vi.mock('../../api', () => ({
  getLatestMessages: vi.fn(),
  pageMessageHistory: vi.fn(),
  searchMessages: vi.fn(),
  getMessagesByChatId: vi.fn()
}))

import { getLatestMessages, pageMessageHistory, searchMessages } from '../../api'
import MessageList from './MessageList.vue'

describe('MessageList', () => {
  beforeEach(() => {
    vi.mocked(getLatestMessages).mockReset()
    vi.mocked(pageMessageHistory).mockReset()
    vi.mocked(pageMessageHistory).mockResolvedValue({
      code: 1,
      msg: 'ok',
      data: { data: [], hasMore: false, nextRowKey: '' }
    } as any)
  })

  it('loads the first page from the cursor endpoint', async () => {
    const Host = defineComponent({
      setup: () => () => h(KeepAlive, null, { default: () => h(MessageList) })
    })
    const wrapper = mount(Host, { global: { plugins: [ElementPlus] } })

    await flushPromises()

    expect(pageMessageHistory).toHaveBeenCalledTimes(1)
    expect(pageMessageHistory).toHaveBeenCalledWith({ limit: 50 })
    expect(getLatestMessages).not.toHaveBeenCalled()
    wrapper.unmount()
  })

  it('搜索后清空游标，不再显示「加载更多」（CH7W-112 回归）', async () => {
    vi.mocked(searchMessages).mockReset()
    vi.mocked(searchMessages).mockResolvedValue({
      code: 1,
      msg: 'ok',
      data: { data: [{ msgId: '2', chatId: 'c1', msgContent: 'hit', msgFormat: 1 }] }
    } as any)
    vi.mocked(pageMessageHistory).mockResolvedValue({
      code: 1,
      msg: 'ok',
      data: { data: [{ msgId: '1', chatId: 'c1', msgContent: 'hi', msgFormat: 1 }], hasMore: true, nextRowKey: '1_1' }
    } as any)

    const Host = defineComponent({
      setup: () => () => h(KeepAlive, null, { default: () => h(MessageList) })
    })
    const wrapper = mount(Host, { global: { plugins: [ElementPlus] } })
    await flushPromises()

    // 首屏有更多数据时，「加载更多」可见（说明游标有效）
    expect(wrapper.text()).toContain('加载更多')

    await wrapper.find('input[placeholder="请输入消息内容关键字"]').setValue('hit')
    const searchBtn = wrapper.findAll('button').find((b) => b.text().includes('搜'))
    await searchBtn!.trigger('click')
    await flushPromises()

    expect(searchMessages).toHaveBeenCalled()
    // 搜索结果不该继续挂全局游标，否则点「加载更多」会追加非命中消息
    expect(wrapper.text()).not.toContain('加载更多')
    wrapper.unmount()
  })
})
