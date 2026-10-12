import { describe, expect, it } from 'vitest'
import { escapeHtml, highlightHtml } from './highlight'

describe('escapeHtml', () => {
  it('转义 HTML 元字符', () => {
    expect(escapeHtml(`<img src=x onerror="alert(1)">`))
      .toBe('&lt;img src=x onerror=&quot;alert(1)&quot;&gt;')
    expect(escapeHtml("a & b 'c'")).toBe('a &amp; b &#39;c&#39;')
  })
})

describe('highlightHtml（消息正文渲染）', () => {
  it('没有关键词时按纯文本输出，不产生标签', () => {
    const out = highlightHtml('<script>alert(1)</script>', '')
    expect(out).not.toContain('<script>')
    expect(out).toContain('&lt;script&gt;')
  })

  it('正文含 <img onerror> 时不产生任何标签（除自身生成的 mark）', () => {
    const out = highlightHtml('<img src=x onerror=alert(1)>', '')
    // 去掉本函数自己生成的标签后，不应再残留任何 "<"
    expect(out.replace(/<\/?mark[^>]*>/g, '')).not.toContain('<')
  })

  it('带关键词时同样不产生用户标签', () => {
    const out = highlightHtml('<img src=x onerror=alert(1)>', 'img')
    expect(out.replace(/<\/?mark[^>]*>/g, '')).not.toContain('<')
    expect(out).toMatch(/<mark[^>]*>img<\/mark>/)
  })

  it('关键词高亮仍然生效，且只高亮命中片段', () => {
    const out = highlightHtml('你好，世界', '世界')
    expect(out).toContain('你好，<mark')
    expect(out).toContain('世界</mark>')
  })

  it('关键词本身含 HTML 时不破坏转义（关键词按原文匹配、命中片段再转义）', () => {
    const out = highlightHtml('a<b>c', '<b>')
    expect(out).toContain('&lt;')
    expect(out).toMatch(/<mark[^>]*>&lt;b&gt;<\/mark>/)
  })

  it('关键词落在转义实体内部时不切碎实体（复核 P2-1 回归）', () => {
    // 正文是 `a & b`，搜索 `amp` 不应命中转义后的 `&amp;`
    const out = highlightHtml('a & b', 'amp')
    expect(out).toBe('a &amp; b')
    expect(out).not.toContain('<mark')

    // 正文含 `<`，搜索 `lt` / `gt` / `quot` / `39` 同理
    expect(highlightHtml('价格 1<2', 'lt')).toBe('价格 1&lt;2')
    expect(highlightHtml('say "hi"', 'quot')).toBe('say &quot;hi&quot;')
    expect(highlightHtml("it's", '39')).toBe('it&#39;s')
  })

  it('关键词与实体内容相同但原文确有该子串时正常高亮', () => {
    // 正文里真的有 `amp` 三个字母 → 应高亮，且周围实体不受影响
    const out = highlightHtml('a & amp; b', 'amp')
    expect(out).toContain('a &amp; <mark')
    expect(out).toContain('amp</mark>; b')
  })

  it('空内容返回空串', () => {
    expect(highlightHtml(undefined, 'x')).toBe('')
    expect(highlightHtml('', 'x')).toBe('')
  })
})
