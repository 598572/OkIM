/**
 * 文件服务（/api/file/**）由 im-business 提供，im-console 没有该路由；
 * 且网关只放行白名单形态 `/im-business/api/file/s/{base64(相对路径)}`——
 * 直拼 `/api/file/<相对路径>` 会拿到 404 或 200+JSON，图片解码必失败。
 * 形态约定与客户端 `api_constants.dart#getFullAvatarUrl / resolveMediaUrl` 同源（CH7W-050/CH7W-105 实锤）。
 */
const FILE_BASE_URL = (import.meta.env.VITE_FILE_BASE_URL || '/im-business/api/file').replace(/\/$/, '')

const PASSTHROUGH = /^(https?:|data:|blob:)/i

/** 只允许 http(s) 与站点根相对路径；其余带协议的（javascript:/vbscript:/file:…）一律拒绝 */
function hasForbiddenScheme(raw: string): boolean {
  return /^[a-z][a-z0-9+.-]*:/i.test(raw) && !/^https?:/i.test(raw)
}

/** UTF-8 安全的 base64（btoa 只接受 Latin-1，中文路径必须先转字节） */
function base64EncodeUtf8(value: string): string {
  const bytes = new TextEncoder().encode(value)
  let binary = ''
  bytes.forEach((byte) => {
    binary += String.fromCharCode(byte)
  })
  return btoa(binary)
}

/** 将后端返回的头像短码/相对路径转换成浏览器可访问的文件地址。 */
export function resolveAvatarUrl(value?: string | null): string {
  const raw = value?.trim()
  if (!raw) return ''
  // 完整 URL / data / blob，以及已拼好的绝对路径：原样返回（幂等）
  if (PASSTHROUGH.test(raw) || raw.startsWith('/')) return raw
  // 已是 `s/{base64}` 短码形态：只补前缀，避免二次编码
  if (raw.startsWith('s/')) return `${FILE_BASE_URL}/${raw}`
  return `${FILE_BASE_URL}/s/${base64EncodeUtf8(raw)}`
}

/**
 * 消息正文里的 url（媒体/文件/链接，发送方可控，会进 `:src` / `:href`）：
 * - http(s)：原样；
 * - `//host`、`javascript:` 等危险形态：返回空串，调用方据此不渲染该元素；
 * - 根相对路径 `/x`：原样；
 * - 相对路径：按与客户端一致的约定规范化（`api/…` 补服务前缀、`s/…` 补短码前缀、其余编码成短码）。
 *
 * 相对路径不能直接丢弃：服务端历史上会下发相对路径（CH7W-050），丢掉会让媒体整块不渲染。
 */
export function resolveContentUrl(value?: string | null): string {
  const raw = value?.trim()
  if (!raw) return ''
  if (/^https?:\/\//i.test(raw)) return raw
  if (raw.startsWith('//')) return ''      // 协议相对地址会跳外站
  if (raw.startsWith('/')) return raw      // 站点根相对路径
  if (hasForbiddenScheme(raw)) return ''   // javascript: / data: / vbscript: 等
  if (raw.startsWith('api/')) return `/im-business/${raw}`
  if (raw.startsWith('s/')) return `${FILE_BASE_URL}/${raw}`
  return `${FILE_BASE_URL}/s/${base64EncodeUtf8(raw)}`
}
