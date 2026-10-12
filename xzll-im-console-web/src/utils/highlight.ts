const HTML_ESCAPES: Record<string, string> = {
  '&': '&amp;',
  '<': '&lt;',
  '>': '&gt;',
  '"': '&quot;',
  "'": '&#39;'
}

/** 转义 HTML 元字符：消息正文来自任意 IM 用户，直接进 v-html 就是存储型 XSS。 */
export function escapeHtml(text: string): string {
  return text.replace(/[&<>"']/g, (ch) => HTML_ESCAPES[ch]!)
}

const MARK_STYLE = 'background-color: #ffeb3b; padding: 0 2px; border-radius: 2px;'

/**
 * 把消息正文渲染成可安全交给 `v-html` 的字符串（元素文本上下文）。
 *
 * 实现按**原文切片**：在原始字符串上定位关键词，命中片段与前后的普通片段分别转义后拼接。
 * 不能「先整体转义再匹配」——那样关键词会落进 `&amp;`/`&lt;` 这类实体内部
 * （例如搜索 `amp`、`lt`、`quot`、`39`），把实体切开导致页面显示错字。
 */
export function highlightHtml(content: string | undefined, keyword?: string | null): string {
  if (!content) return ''
  const kw = keyword?.trim()
  if (!kw) return escapeHtml(content)

  const pattern = new RegExp(kw.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'gi')
  let out = ''
  let last = 0
  let match = pattern.exec(content)
  while (match !== null) {
    out += escapeHtml(content.slice(last, match.index))
    out += `<mark style="${MARK_STYLE}">${escapeHtml(match[0])}</mark>`
    last = match.index + match[0].length
    // 关键词为空串时正则可能零长匹配，推进游标避免死循环
    if (match[0].length === 0) pattern.lastIndex += 1
    match = pattern.exec(content)
  }
  return out + escapeHtml(content.slice(last))
}
