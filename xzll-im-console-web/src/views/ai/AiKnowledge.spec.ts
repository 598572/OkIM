import { flushPromises, mount } from '@vue/test-utils'
import { UploadFilled } from '@element-plus/icons-vue'
import ElementPlus from 'element-plus'
import { beforeEach, describe, expect, it, vi } from 'vitest'

vi.mock('../../api', () => ({
  pageAiKnowledge: vi.fn(),
  addAiKnowledge: vi.fn(),
  updateAiKnowledge: vi.fn(),
  deleteAiKnowledge: vi.fn()
}))

import { pageAiKnowledge, updateAiKnowledge } from '../../api'
import AiKnowledge from './AiKnowledge.vue'

describe('AiKnowledge', () => {
  const record = {
    id: 1,
    category: 'message',
    question: '如何发送消息？',
    answer: '打开会话后输入内容。',
    keywords: '',
    hitCount: 0,
    status: 1,
    createTime: '2026-09-01 10:00:00',
    updateTime: '2026-09-01 10:00:00'
  }

  beforeEach(() => {
    record.status = 1
    vi.mocked(pageAiKnowledge).mockReset()
    vi.mocked(updateAiKnowledge).mockReset()
    vi.mocked(pageAiKnowledge).mockResolvedValue({
      code: 1,
      message: 'ok',
      msg: 'ok',
      data: { records: [record], total: 1, size: 10, current: 1, pages: 1 }
    })
  })

  it('restores the switch value when the status update fails', async () => {
    vi.mocked(updateAiKnowledge).mockRejectedValue(new Error('network error'))
    const wrapper = mount(AiKnowledge, {
      global: { plugins: [ElementPlus], components: { UploadFilled } }
    })
    await flushPromises()

    const statusSwitch = wrapper.findComponent({ name: 'ElSwitch' })
    statusSwitch.vm.$emit('update:modelValue', 0)
    statusSwitch.vm.$emit('change', 0)
    await flushPromises()

    expect(updateAiKnowledge).toHaveBeenCalledWith({ id: 1, status: 0 })
    expect(record.status).toBe(1)
    wrapper.unmount()
  })
})
