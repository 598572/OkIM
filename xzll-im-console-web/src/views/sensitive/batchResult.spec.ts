import { describe, expect, it } from 'vitest'
import { describeBatchResult } from './batchResult'

describe('describeBatchResult', () => {
  it('全部成功时报成功与真实条数', () => {
    expect(describeBatchResult('删除', 3, 0)).toEqual({ type: 'success', text: '已删除 3 个敏感词' })
  })

  it('全部失败时报失败', () => {
    expect(describeBatchResult('删除', 0, 2)).toEqual({ type: 'error', text: '2 个敏感词删除失败' })
  })

  it('部分成功时不报成整体成功或整体失败', () => {
    expect(describeBatchResult('删除', 2, 1)).toEqual({
      type: 'warning',
      text: '已删除 2 个，1 个失败，请重试'
    })
  })
})
