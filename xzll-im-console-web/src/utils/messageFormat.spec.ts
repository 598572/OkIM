import { describe, expect, it } from 'vitest'
import { MSG_FORMAT_TEXT, getMsgFormatText } from './messageFormat'

describe('getMsgFormatText', () => {
  it('与后端 MsgFormatEnum 的 1~10、12 全部对齐', () => {
    expect(getMsgFormatText(1)).toBe('文本')
    expect(getMsgFormatText(2)).toBe('语音')
    expect(getMsgFormatText(3)).toBe('位置')
    expect(getMsgFormatText(4)).toBe('图片')
    expect(getMsgFormatText(5)).toBe('视频')
    expect(getMsgFormatText(6)).toBe('文件')
    expect(getMsgFormatText(7)).toBe('表情')
    expect(getMsgFormatText(8)).toBe('链接')
    expect(getMsgFormatText(9)).toBe('系统')
    expect(getMsgFormatText(10)).toBe('撤回')
    expect(getMsgFormatText(12)).toBe('通话')
  })

  it('枚举覆盖 11 个码值，2 是语音、4 是图片（会话页曾整体错位）', () => {
    expect(Object.keys(MSG_FORMAT_TEXT)).toHaveLength(11)
    expect(getMsgFormatText(2)).not.toBe(getMsgFormatText(4))
    expect(getMsgFormatText(4)).toBe('图片')
  })

  it('未知码值回落到带码值的文案，便于排查', () => {
    expect(getMsgFormatText(99)).toBe('未知(99)')
  })

  it('空值返回未知而不是默认成文本', () => {
    expect(getMsgFormatText(undefined)).toBe('未知')
    expect(getMsgFormatText(null)).toBe('未知')
  })
})
