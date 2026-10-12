/**
 * CSV 导出纯函数工具
 * 不依赖任何第三方库，便于单元测试
 */

/**
 * 将对象数组转为 CSV 字符串
 * - 表头取所有行的 key 并集（按出现顺序，第一行为准）
 * - null/undefined 值置为空串
 * - 可能被表格软件解释为公式的值加单引号前缀
 * - 含逗号/双引号/换行的字段用双引号包裹，内部双引号转义为 ""
 * @param rows 要导出的行数据
 */
export function toCsv(rows: Record<string, any>[]): string {
  if (!rows.length) return ''

  // 收集表头：所有行 key 的并集，保持出现顺序
  const headers: string[] = []
  const seen = new Set<string>()
  for (const row of rows) {
    for (const key of Object.keys(row)) {
      if (!seen.has(key)) {
        seen.add(key)
        headers.push(key)
      }
    }
  }

  const escapeCell = (value: any): string => {
    if (value === null || value === undefined) return ''
    const raw = String(value)
    const str = /^[=+\-@\t\r]/.test(raw) ? `'${raw}` : raw
    if (/[",\n\r]/.test(str)) {
      return `"${str.replace(/"/g, '""')}"`
    }
    return str
  }

  const headerLine = headers.map(escapeCell).join(',')
  const bodyLines = rows.map((row) => headers.map((h) => escapeCell(row[h])).join(','))
  return [headerLine, ...bodyLines].join('\n')
}
