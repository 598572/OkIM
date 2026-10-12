// 通用响应类型
export interface ApiResponse<T = any> {
  code: number
  message: string
  /** 后端实际字段名（WebBaseResponse.msg） */
  msg?: string
  data: T
}

// 分页参数
export interface PageParams {
  pageNum: number
  pageSize: number
}

// 分页结果
export interface PageResult<T> {
  records: T[]
  total: number
  size: number
  current: number
  pages: number
}

// 用户类型
export interface User {
  id: number
  /** @deprecated 后端 UserVO 不返回 odl* 字段（历史遗留命名），头像请用 headImage */
  odlId: string
  /** @deprecated 同上 */
  odlName: string
  /** @deprecated 同上；头像字段实际为 headImage */
  odlIconUrl: string
  /** 后端 UserVO 实际返回的头像字段（相对路径短码，经 resolveAvatarUrl 转成可访问地址） */
  headImage?: string
  userId: string
  userName: string
  userFullName: string
  sex: number
  sexDesc: string
  phone: string
  registerTerminalType: number
  terminalTypeDesc: string
  status: number
  statusDesc: string
  createTime: string
  updateTime: string
  online: boolean
  friendCount: number
}

// 用户查询参数
export interface UserQueryParams extends PageParams {
  keyword?: string
  userId?: string
  sex?: number
  terminalType?: number
}

// 好友关系类型
export interface FriendRelation {
  id: number
  userId: string
  userName: string
  friendId: string
  friendName: string
  blackFlag: number
  blackFlagDesc: string
  delFlag: number
  createTime: string
  updateTime: string
}

// 好友查询参数
export interface FriendQueryParams extends PageParams {
  keyword?: string
  userId?: string
  friendId?: string
  blackFlag?: number
}

// 敏感词类型
export interface SensitiveWord {
  id: number
  word: string
  wordType: number
  category: string // 前端显示用，实际是wordType映射
  status: number
  createTime: string
  updateTime: string
}

// 敏感词查询参数
export interface SensitiveWordQueryParams extends PageParams {
  keyword?: string
  wordType?: number
  status?: number
}

// wordType映射表
export const WORD_TYPE_MAP: Record<number, string> = {
  1: '政治敏感',
  2: '色情低俗',
  3: '暴力血腥',
  4: '广告营销',
  5: '其他'
}

// 仪表盘数据
export interface DashboardStats {
  totalUsers: number
  todayNewUsers: number
  onlineUsers: number
  todayMessages: number
  totalMessages: number
  totalFriendRelations: number
  messageTps: number
  usersByTerminal: Record<string, number>
  messagesTrend: Record<string, number>
  usersTrend: Record<string, number>
}

// 菜单项
export interface MenuItem {
  path: string
  title: string
  icon?: string
  children?: MenuItem[]
  hidden?: boolean
}

// 话题管理（既有页面 TopicList 的类型补齐——构建缺口修复）
export interface Topic {
  id?: number
  title?: string
  content?: string
  status?: number
  createdAt?: string
  createTime?: string
  postCount?: number
  statusDesc?: string
  startDate?: string
  endDate?: string
  coverUrl?: string
  description?: string
}

export interface TopicQueryParams {
  current?: number
  size?: number
  keyword?: string
  status?: number | null
}

// 群组管理（既有页面 GroupList/GroupDetail 的类型补齐——构建缺口修复）
export interface Group {
  groupId?: string
  groupName?: string
  groupAvatar?: string
  groupDesc?: string
  description?: string
  notice?: string
  announcement?: string
  ownerName?: string
  ownerId?: string
  currentCount?: number
  maxMemberCount?: number
  groupType?: string | number
  allMuted?: number | boolean
  status?: number | string
  createTime?: string
}

export interface GroupMember {
  userId?: string
  nickname?: string
  memberRole?: number
  joinTime?: string
  status?: number
}

export interface GroupQueryParams {
  current?: number
  size?: number
  keyword?: string
  status?: number | null
}

export interface DissolvableGroup {
  groupId?: string
  groupName?: string
}
