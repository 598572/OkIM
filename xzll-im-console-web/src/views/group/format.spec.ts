import { describe, it, expect } from 'vitest'
import { formatTs } from './format'

// 用本地时间构造输入，避免测试断言依赖运行环境时区
const localTs = (y: number, mo: number, d: number, h: number, mi: number, s: number) =>
  new Date(y, mo - 1, d, h, mi, s).getTime()

describe('formatTs', () => {
  it('number 毫秒时间戳格式化为 yyyy-MM-dd HH:mm:ss', () => {
    expect(formatTs(localTs(2026, 8, 25, 10, 30, 45))).toBe('2026-08-25 10:30:45')
  })

  it('string 数字字符串兼容处理', () => {
    expect(formatTs(String(localTs(2026, 8, 25, 10, 30, 45)))).toBe('2026-08-25 10:30:45')
  })

  it('补零：月/日/时/分/秒不足两位补 0', () => {
    expect(formatTs(localTs(2026, 1, 2, 3, 4, 5))).toBe('2026-01-02 03:04:05')
  })

  it('null / undefined / 空串返回 -', () => {
    expect(formatTs(null)).toBe('-')
    expect(formatTs(undefined)).toBe('-')
    expect(formatTs('')).toBe('-')
  })

  it('非法输入返回 -', () => {
    expect(formatTs('abc')).toBe('-')
    expect(formatTs(0)).toBe('-')
    expect(formatTs(-1)).toBe('-')
    expect(formatTs(Number.NaN)).toBe('-')
  })
})
