import { describe, expect, it } from 'vitest'
import { resolveAvatarUrl, resolveContentUrl } from './fileUrl'

describe('resolveAvatarUrl', () => {
  it('把相对路径编码成网关白名单短码形态（文件服务在 im-business）', () => {
    expect(resolveAvatarUrl('146537663488/avatar/d180a61b-3ea0-4e2f-a236-7f463fe86e23.jpg'))
      .toBe('/im-business/api/file/s/MTQ2NTM3NjYzNDg4L2F2YXRhci9kMTgwYTYxYi0zZWEwLTRlMmYtYTIzNi03ZjQ2M2ZlODZlMjMuanBn')
  })

  it('已是 s/ 短码前缀时只补前缀，不二次编码', () => {
    expect(resolveAvatarUrl('s/MTQ2NTM3NjYzNDg4')).toBe('/im-business/api/file/s/MTQ2NTM3NjYzNDg4')
  })

  it('绝对路径与完整 URL 原样返回', () => {
    expect(resolveAvatarUrl('https://cdn.example.com/a.png')).toBe('https://cdn.example.com/a.png')
    expect(resolveAvatarUrl('data:image/png;base64,abc')).toBe('data:image/png;base64,abc')
    expect(resolveAvatarUrl('http://47.93.209.60:8090/im-business/api/file/s/MTQ3')).toBe(
      'http://47.93.209.60:8090/im-business/api/file/s/MTQ3'
    )
  })

  it('已是文件服务地址时不重复拼接（幂等）', () => {
    const once = resolveAvatarUrl('146537663488/avatar/a.jpg')
    expect(resolveAvatarUrl(once)).toBe(once)
  })

  it('空值返回空串', () => {
    expect(resolveAvatarUrl('')).toBe('')
    expect(resolveAvatarUrl(null)).toBe('')
    expect(resolveAvatarUrl(undefined)).toBe('')
    expect(resolveAvatarUrl('   ')).toBe('')
  })

  it('含中文的路径按 UTF-8 编码（与客户端 base64Encode(utf8.encode) 同源）', () => {
    expect(resolveAvatarUrl('1001/avatar/头像.jpg'))
      .toBe('/im-business/api/file/s/MTAwMS9hdmF0YXIv5aS05YOPLmpwZw==')
  })
})

describe('resolveContentUrl（消息正文里的 url，发送方可控）', () => {
  it('放行 http(s) 与站点根相对路径', () => {
    expect(resolveContentUrl('https://cdn.example.com/a.png')).toBe('https://cdn.example.com/a.png')
    expect(resolveContentUrl('http://47.93.209.60:8090/im-business/api/file/s/abc')).toBe(
      'http://47.93.209.60:8090/im-business/api/file/s/abc'
    )
    expect(resolveContentUrl('/im-business/api/file/s/abc')).toBe('/im-business/api/file/s/abc')
  })

  it('拦截可执行协议与协议相对地址（大小写、空白都不能绕过）', () => {
    expect(resolveContentUrl('javascript:alert(1)')).toBe('')
    expect(resolveContentUrl('JavaScript:alert(1)')).toBe('')
    expect(resolveContentUrl('  javascript:alert(1)  ')).toBe('')
    expect(resolveContentUrl('vbscript:msgbox(1)')).toBe('')
    expect(resolveContentUrl('data:text/html;base64,PHNjcmlwdD4=')).toBe('')
    expect(resolveContentUrl('//evil.example.com/x')).toBe('')
  })

  it('相对路径按约定规范化（不整块丢弃）', () => {
    expect(resolveContentUrl('api/file/uploadImage/abc.jpg')).toBe('/im-business/api/file/uploadImage/abc.jpg')
    expect(resolveContentUrl('s/MTQ2NTM3NjYzNDg4')).toBe('/im-business/api/file/s/MTQ2NTM3NjYzNDg4')
    expect(resolveContentUrl('146537663488/chat/a.jpg')).toBe(
      '/im-business/api/file/s/MTQ2NTM3NjYzNDg4L2NoYXQvYS5qcGc='
    )
  })

  it('空值返回空串', () => {
    expect(resolveContentUrl('')).toBe('')
    expect(resolveContentUrl(undefined)).toBe('')
    expect(resolveContentUrl(null)).toBe('')
    expect(resolveContentUrl('   ')).toBe('')
  })
})
