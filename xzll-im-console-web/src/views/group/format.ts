// 毫秒时间戳格式化为 yyyy-MM-dd HH:mm:ss
// 兼容 number（毫秒 Long）与 string（数字字符串），非法输入返回 '-'
export function formatTs(input: number | string | null | undefined): string {
  if (input === null || input === undefined || input === '') return '-'
  const ts = typeof input === 'string' ? Number(input) : input
  if (Number.isNaN(ts) || ts <= 0) return '-'
  const d = new Date(ts)
  const pad = (n: number) => String(n).padStart(2, '0')
  return (
    `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ` +
    `${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`
  )
}
