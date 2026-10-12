/**
 * 消息格式文案的唯一来源，与后端 `im-common/.../MsgFormatEnum.java` 一一对应：
 * 1 文本 / 2 语音 / 3 位置 / 4 图片 / 5 视频 / 6 文件 / 7 表情 / 8 链接 / 9 系统 / 10 撤回 / 12 通话。
 * 消息管理页与会话管理页必须共用本表，避免同一消息在两页显示成不同格式。
 */
export const MSG_FORMAT_TEXT: Readonly<Record<number, string>> = Object.freeze({
  1: '文本',
  2: '语音',
  3: '位置',
  4: '图片',
  5: '视频',
  6: '文件',
  7: '表情',
  8: '链接',
  9: '系统',
  10: '撤回',
  12: '通话'
})

export function getMsgFormatText(format?: number | null): string {
  if (format == null) return '未知'
  return MSG_FORMAT_TEXT[format] ?? `未知(${format})`
}
