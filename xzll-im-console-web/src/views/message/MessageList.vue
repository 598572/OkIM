<template>
  <div class="message-list">
    <!-- 搜索表单 -->
    <el-card shadow="never" class="search-card">
      <el-form :model="queryParams" inline>
        <el-form-item label="消息内容">
          <el-input
            v-model="queryParams.content"
            placeholder="请输入消息内容关键字"
            clearable
            style="width: 200px"
          />
        </el-form-item>
        <el-form-item label="发送方ID">
          <el-input
            v-model="queryParams.fromUserId"
            placeholder="请输入发送方ID"
            clearable
            style="width: 160px"
          />
        </el-form-item>
        <el-form-item label="接收方ID">
          <el-input
            v-model="queryParams.toUserId"
            placeholder="请输入接收方ID"
            clearable
            style="width: 160px"
          />
        </el-form-item>
        <el-form-item label="会话ID">
          <el-input
            v-model="queryParams.chatId"
            placeholder="请输入会话ID"
            clearable
            style="width: 200px"
          />
        </el-form-item>
        <el-form-item>
          <el-button type="primary" icon="Search" @click="handleSearch">搜索</el-button>
          <el-button icon="Refresh" @click="handleReset">重置</el-button>
          <el-button type="success" icon="Download" @click="loadLatestMessages(true)">最新消息</el-button>
          <el-button
            :icon="showAdvancedSearch ? 'ArrowUp' : 'ArrowDown'"
            @click="showAdvancedSearch = !showAdvancedSearch"
          >
            {{ showAdvancedSearch ? '收起' : '高级搜索' }}
          </el-button>
        </el-form-item>
      </el-form>

      <!-- 高级搜索折叠面板 -->
      <el-collapse-transition>
        <div v-show="showAdvancedSearch" class="advanced-search">
          <el-divider style="margin: 12px 0" />
          <el-form :model="queryParams" inline>
            <el-form-item label="消息状态">
              <el-select v-model="queryParams.msgStatus" placeholder="全部" clearable style="width: 140px">
                <el-option label="已达服务器" :value="1" />
                <el-option label="离线" :value="2" />
                <el-option label="未读" :value="3" />
                <el-option label="已读" :value="4" />
                <el-option label="发送失败" :value="-1" />
              </el-select>
            </el-form-item>

            <el-form-item label="消息格式">
              <el-select v-model="queryParams.msgFormat" placeholder="全部" clearable style="width: 140px">
                <el-option label="文本" :value="1" />
                <el-option label="语音" :value="2" />
                <el-option label="地理位置" :value="3" />
                <el-option label="图片" :value="4" />
                <el-option label="视频" :value="5" />
                <el-option label="文件" :value="6" />
                <el-option label="表情" :value="7" />
                <el-option label="链接" :value="8" />
                <el-option label="系统消息" :value="9" />
                <el-option label="撤回" :value="10" />
              </el-select>
            </el-form-item>

            <el-form-item label="撤回状态">
              <el-select v-model="queryParams.withdrawFlag" placeholder="全部" clearable style="width: 120px">
                <el-option label="正常" :value="0" />
                <el-option label="已撤回" :value="1" />
              </el-select>
            </el-form-item>

            <el-form-item label="时间范围">
              <el-date-picker
                v-model="dateRange"
                type="datetimerange"
                range-separator="至"
                start-placeholder="开始时间"
                end-placeholder="结束时间"
                format="YYYY-MM-DD HH:mm:ss"
                value-format="YYYY-MM-DD HH:mm:ss"
                style="width: 360px"
              />
            </el-form-item>
          </el-form>
        </div>
      </el-collapse-transition>
    </el-card>

    <!-- 数据表格 -->
    <el-card shadow="never" class="table-card">
      <template #header>
        <div class="card-header">
          <span>聊天消息记录</span>
          <el-tag type="info">已加载 {{ tableData.length }} 条</el-tag>
        </div>
      </template>

      <!-- 失败态与空结果区分：失败可重试，不显示成「没有数据」 -->
      <el-empty v-if="loadError" description="消息加载失败，请检查网络后重试">
        <el-button type="primary" @click="loadLatestMessages(true)">重试</el-button>
      </el-empty>

      <el-table
        v-else
        v-loading="loading"
        :data="tableData"
        stripe
        border
        style="width: 100%"
        max-height="600"
      >
        <el-table-column prop="msgId" label="消息ID" width="200" show-overflow-tooltip />
        <el-table-column prop="chatId" label="会话ID" width="180" show-overflow-tooltip />
        <el-table-column prop="fromUserId" label="发送方" width="120" />
        <el-table-column prop="toUserId" label="接收方" width="120" />
        <el-table-column label="消息内容" min-width="260">
          <template #default="{ row }">
            <div class="msg-content-cell">
              <!-- 格式标签 -->
              <el-tag :type="getMsgFormatTagType(row.msgFormat)" size="small" class="format-tag">
                {{ getMsgFormatText(row.msgFormat) }}
              </el-tag>
              <!-- 富内容渲染 -->
              <span class="content-preview">
                <!-- 文本消息 -->
                <span v-if="row.msgFormat === 1 || !row.msgFormat" class="text-content"
                      v-html="highlightContent(row.msgContent)" />
                <!-- 语音消息 format=2 -->
                <span v-else-if="row.msgFormat === 2" class="media-info">
                  🎵 {{ getVoiceDuration(row.msgContent) }}
                </span>
                <!-- 地理位置 format=3 -->
                <span v-else-if="row.msgFormat === 3" class="media-info">
                  📍 {{ getLocationName(row.msgContent) }}
                </span>
                <!-- 图片消息 format=4 -->
                <span v-else-if="row.msgFormat === 4" class="image-preview">
                  <el-image
                    v-if="getMediaUrl(row.msgContent)"
                    :src="getMediaUrl(row.msgContent)"
                    :preview-src-list="[getMediaUrl(row.msgContent)]"
                    fit="cover"
                    style="width: 60px; height: 60px; border-radius: 4px;"
                    lazy
                  />
                  <span v-else class="text-content">[图片]</span>
                </span>
                <!-- 视频消息 format=5 -->
                <span v-else-if="row.msgFormat === 5" class="media-info">
                  🎬 {{ getVideoDuration(row.msgContent) }}
                  <a v-if="getMediaUrl(row.msgContent)" :href="getMediaUrl(row.msgContent)" target="_blank" class="media-link">播放</a>
                </span>
                <!-- 文件消息 format=6 -->
                <span v-else-if="row.msgFormat === 6" class="media-info">
                  📎 {{ getFileName(row.msgContent) }}
                  <span class="file-size">{{ formatFileSize(getFileSize(row.msgContent)) }}</span>
                  <a v-if="getMediaUrl(row.msgContent)" :href="getMediaUrl(row.msgContent)" target="_blank" class="media-link">下载</a>
                </span>
                <!-- 表情消息 format=7 -->
                <span v-else-if="row.msgFormat === 7" class="media-info">
                  😊 {{ getEmojiId(row.msgContent) }}
                </span>
                <!-- 链接消息 format=8 -->
                <span v-else-if="row.msgFormat === 8" class="media-info">
                  🔗 {{ getLinkTitle(row.msgContent) }}
                  <a v-if="getLinkUrl(row.msgContent)" :href="getLinkUrl(row.msgContent)" target="_blank" class="media-link">打开</a>
                </span>
                <!-- 系统消息 format=9 -->
                <span v-else-if="row.msgFormat === 9" class="text-content system-msg">
                  {{ row.msgContent }}
                </span>
                <!-- 撤回消息 format=10 -->
                <span v-else-if="row.msgFormat === 10" class="text-content recall-msg">
                  {{ getRecallTip(row.msgContent) }}
                </span>
                <!-- 未知格式 -->
                <span v-else class="text-content">{{ row.msgContent }}</span>
              </span>
            </div>
          </template>
        </el-table-column>
        <el-table-column label="消息状态" width="100" align="center">
          <template #default="{ row }">
            <el-tag :type="getMsgStatusType(row.msgStatus)" size="small">
              {{ getMsgStatusText(row.msgStatus) }}
            </el-tag>
          </template>
        </el-table-column>
        <el-table-column label="撤回状态" width="90" align="center">
          <template #default="{ row }">
            <el-tag :type="row.withdrawFlag === 1 ? 'danger' : 'success'" size="small">
              {{ row.withdrawFlag === 1 ? '已撤回' : '正常' }}
            </el-tag>
          </template>
        </el-table-column>
        <el-table-column label="发送时间" width="180">
          <template #default="{ row }">
            {{ formatTime(row.msgCreateTime) }}
          </template>
        </el-table-column>
        <el-table-column label="操作" width="120" fixed="right">
          <template #default="{ row }">
            <el-button type="primary" link size="small" @click="handleViewDetail(row)">
              详情
            </el-button>
            <el-button type="warning" link size="small" @click="handleViewChat(row)">
              查看会话
            </el-button>
          </template>
        </el-table-column>
      </el-table>

      <!-- 加载更多 -->
      <div class="load-more" v-if="hasMore">
        <el-button type="primary" text :loading="loading" @click="loadMore">
          加载更多
        </el-button>
      </div>
    </el-card>

    <!-- 消息详情对话框 -->
    <el-dialog v-model="detailDialogVisible" title="消息详情" width="680px">
      <el-descriptions :column="2" border>
        <el-descriptions-item label="消息ID" :span="2">{{ currentMessage?.msgId }}</el-descriptions-item>
        <el-descriptions-item label="会话ID" :span="2">{{ currentMessage?.chatId }}</el-descriptions-item>
        <el-descriptions-item label="发送方">{{ currentMessage?.fromUserId }}</el-descriptions-item>
        <el-descriptions-item label="接收方">{{ currentMessage?.toUserId }}</el-descriptions-item>
        <el-descriptions-item label="消息格式">
          <el-tag :type="getMsgFormatTagType(currentMessage?.msgFormat)">
            {{ getMsgFormatText(currentMessage?.msgFormat) }}
          </el-tag>
        </el-descriptions-item>
        <el-descriptions-item label="消息状态">
          <el-tag :type="getMsgStatusType(currentMessage?.msgStatus)">
            {{ getMsgStatusText(currentMessage?.msgStatus) }}
          </el-tag>
        </el-descriptions-item>
        <el-descriptions-item label="发送时间" :span="2">
          {{ formatTime(currentMessage?.msgCreateTime) }}
        </el-descriptions-item>
        <el-descriptions-item label="消息内容" :span="2">
          <!-- 图片详情预览 -->
          <div v-if="currentMessage?.msgFormat === 4" class="detail-media">
            <el-image
              v-if="getMediaUrl(currentMessage?.msgContent)"
              :src="getMediaUrl(currentMessage?.msgContent)"
              :preview-src-list="[getMediaUrl(currentMessage?.msgContent)]"
              fit="contain"
              style="max-width: 300px; max-height: 300px; border-radius: 8px;"
            />
            <div class="detail-content raw-json">{{ currentMessage?.msgContent }}</div>
          </div>
          <!-- 视频详情 -->
          <div v-else-if="currentMessage?.msgFormat === 5" class="detail-media">
            <video
              v-if="getMediaUrl(currentMessage?.msgContent)"
              :src="getMediaUrl(currentMessage?.msgContent)"
              controls
              style="max-width: 400px; max-height: 280px; border-radius: 8px;"
            />
            <div class="detail-content raw-json">{{ currentMessage?.msgContent }}</div>
          </div>
          <!-- 音频详情 -->
          <div v-else-if="currentMessage?.msgFormat === 2" class="detail-media">
            <audio
              v-if="getMediaUrl(currentMessage?.msgContent)"
              :src="getMediaUrl(currentMessage?.msgContent)"
              controls
              style="width: 100%;"
            />
            <div class="detail-content raw-json">{{ currentMessage?.msgContent }}</div>
          </div>
          <!-- 位置详情 -->
          <div v-else-if="currentMessage?.msgFormat === 3" class="detail-media">
            <div class="location-detail">
              <p>📍 <strong>{{ getLocationName(currentMessage?.msgContent) }}</strong></p>
              <p>{{ getLocationAddress(currentMessage?.msgContent) }}</p>
              <p class="latlng">经纬度: {{ getLocationLatLng(currentMessage?.msgContent) }}</p>
              <a
                v-if="getLocationMapUrl(currentMessage?.msgContent)"
                :href="getLocationMapUrl(currentMessage?.msgContent)"
                target="_blank"
                class="map-link"
              >在地图中查看</a>
            </div>
            <div class="detail-content raw-json">{{ currentMessage?.msgContent }}</div>
          </div>
          <!-- 文件详情 -->
          <div v-else-if="currentMessage?.msgFormat === 6" class="detail-media">
            <div class="file-detail">
              <el-icon :size="32"><Document /></el-icon>
              <div class="file-info">
                <p class="file-name">{{ getFileName(currentMessage?.msgContent) }}</p>
                <p class="file-meta">{{ formatFileSize(getFileSize(currentMessage?.msgContent)) }} · {{ getFileExt(currentMessage?.msgContent).toUpperCase() }}</p>
                <a v-if="getMediaUrl(currentMessage?.msgContent)" :href="getMediaUrl(currentMessage?.msgContent)" target="_blank" class="download-btn">
                  <el-button type="primary" size="small">下载文件</el-button>
                </a>
              </div>
            </div>
            <div class="detail-content raw-json">{{ currentMessage?.msgContent }}</div>
          </div>
          <!-- 其他类型（含文本）原始内容 -->
          <div v-else class="detail-content" v-html="highlightContent(currentMessage?.msgContent)"></div>
        </el-descriptions-item>
      </el-descriptions>
    </el-dialog>
  </div>
</template>

<script setup lang="ts">
import { ref, reactive } from 'vue'
import { ElMessage } from 'element-plus'
import { Document } from '@element-plus/icons-vue'
import { pageMessageHistory, searchMessages, getMessagesByChatId } from '../../api'
import { useRefreshOnActivate } from '@/composables/useRefreshOnActivate'
import { getMsgFormatText } from '@/utils/messageFormat'
import { highlightHtml } from '@/utils/highlight'
import { resolveContentUrl } from '@/utils/fileUrl'

interface Message {
  msgId: string
  chatId: string
  fromUserId: string
  toUserId: string
  msgContent: string
  msgFormat: number
  msgStatus: number
  msgCreateTime: number
  createTime: number
  updateTime: number
  withdrawFlag?: number
}

const loading = ref(false)
const loadError = ref(false)
const tableData = ref<Message[]>([])
const hasMore = ref(false)
const lastRowKey = ref('')

// 显示高级搜索
const showAdvancedSearch = ref(false)

// 搜索表单
const queryParams = reactive({
  content: '',
  fromUserId: '',
  toUserId: '',
  chatId: '',
  msgStatus: undefined as number | undefined,
  msgFormat: undefined as number | undefined,
  withdrawFlag: undefined as number | undefined,
  startTime: undefined as number | undefined,
  endTime: undefined as number | undefined
})

// 日期范围
const dateRange = ref<string[]>([])

const detailDialogVisible = ref(false)
const currentMessage = ref<Message | null>(null)

// =============================================
// 文案取自 @/utils/messageFormat（与后端 MsgFormatEnum 唯一对齐来源，
// 会话管理页共用同一份，避免同一消息两页显示不同格式）；
// 这里只保留本页的标签配色。
// =============================================

const FORMAT_TAG_TYPE: Record<number, string> = {
  1: 'info',
  2: 'success',
  3: 'warning',
  4: 'primary',
  5: 'danger',
  6: 'primary',
  7: 'warning',
  8: 'primary',
  9: 'info',
  10: 'danger',
  12: 'danger'
}

const getMsgFormatTagType = (format: number | undefined): string => {
  if (format == null) return 'info'
  return FORMAT_TAG_TYPE[format] ?? 'info'
}

// 格式化时间
const formatTime = (timestamp: number | undefined) => {
  if (!timestamp) return '-'
  const date = new Date(timestamp)
  return date.toLocaleString('zh-CN', {
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit'
  })
}

// 获取消息状态文本
const getMsgStatusText = (status: number | undefined) => {
  const statusMap: Record<number, string> = {
    [-1]: '发送失败',
    1: '已达服务器',
    2: '离线',
    3: '未读',
    4: '已读'
  }
  return statusMap[status ?? 0] || '未知'
}

// 获取消息状态标签类型
const getMsgStatusType = (status: number | undefined) => {
  const typeMap: Record<number, string> = {
    [-1]: 'danger',
    1: 'warning',
    2: 'info',
    3: 'primary',
    4: 'success'
  }
  return typeMap[status ?? 0] || 'info'
}

// 高亮消息内容中的搜索关键字（正文先转义再高亮：消息来自任意用户，直接进 v-html 是存储型 XSS）
const highlightContent = (content: string | undefined) => highlightHtml(content, queryParams.content)

// =============================================
// 各类型消息内容解析工具函数
// =============================================

/** 安全解析 msgContent 为 JSON 对象 */
const parseContentJson = (content: string | undefined): Record<string, any> | null => {
  if (!content) return null
  try {
    return JSON.parse(content)
  } catch {
    return null
  }
}

/** 通用：获取媒体消息的 url 字段 */
// 媒体/链接地址来自消息正文（发送方可控），统一过协议白名单再进 src/href
const getMediaUrl = (content: string | undefined): string => {
  return resolveContentUrl(parseContentJson(content)?.url)
}

/** 语音：时长展示 */
const getVoiceDuration = (content: string | undefined): string => {
  const json = parseContentJson(content)
  if (!json) return '[语音]'
  const dur = json.duration
  return dur ? `${dur}"` : '[语音]'
}

/** 视频：时长展示 */
const getVideoDuration = (content: string | undefined): string => {
  const json = parseContentJson(content)
  if (!json) return '[视频]'
  const dur = json.duration
  if (!dur) return '[视频]'
  const m = Math.floor(dur / 60)
  const s = dur % 60
  return m > 0 ? `${m}分${s}秒` : `${s}秒`
}

/** 地理位置：地点名 */
const getLocationName = (content: string | undefined): string => {
  const json = parseContentJson(content)
  if (!json) return '[位置]'
  return json.name || `${json.lat ?? ''},${json.lng ?? ''}`
}

/** 地理位置：详细地址 */
const getLocationAddress = (content: string | undefined): string => {
  return parseContentJson(content)?.address ?? ''
}

/** 地理位置：lat,lng 字符串 */
const getLocationLatLng = (content: string | undefined): string => {
  const json = parseContentJson(content)
  if (!json) return ''
  return `${json.lat ?? '-'}, ${json.lng ?? '-'}`
}

/** 地理位置：生成高德地图 URL */
const getLocationMapUrl = (content: string | undefined): string => {
  const json = parseContentJson(content)
  if (!json?.lat || !json?.lng) return ''
  return `https://uri.amap.com/marker?position=${json.lng},${json.lat}&name=${encodeURIComponent(json.name ?? '')}&src=im-console&coordinate=gaode&callnative=0`
}

/** 文件：文件名 */
const getFileName = (content: string | undefined): string => {
  return parseContentJson(content)?.name ?? '[文件]'
}

/** 文件：大小 */
const getFileSize = (content: string | undefined): number => {
  return parseContentJson(content)?.size ?? 0
}

/** 文件：扩展名 */
const getFileExt = (content: string | undefined): string => {
  return parseContentJson(content)?.ext ?? ''
}

/** 表情：emojiId */
const getEmojiId = (content: string | undefined): string => {
  const json = parseContentJson(content)
  if (!json) return '[表情]'
  return json.emojiId ? `${json.packageId ?? 'default'}/${json.emojiId}` : '[表情]'
}

/** 链接：标题 */
const getLinkTitle = (content: string | undefined): string => {
  return parseContentJson(content)?.title ?? '[链接]'
}

/** 链接：url */
const getLinkUrl = (content: string | undefined): string => {
  return resolveContentUrl(parseContentJson(content)?.url)
}

/** 撤回：提示文本 */
const getRecallTip = (content: string | undefined): string => {
  const json = parseContentJson(content)
  return json?.tip ?? '[对方撤回了一条消息]'
}

/** 文件大小格式化 */
const formatFileSize = (size: number): string => {
  if (!size) return ''
  if (size < 1024) return `${size} B`
  if (size < 1024 * 1024) return `${(size / 1024).toFixed(1)} KB`
  if (size < 1024 * 1024 * 1024) return `${(size / 1024 / 1024).toFixed(1)} MB`
  return `${(size / 1024 / 1024 / 1024).toFixed(2)} GB`
}

// =============================================
// 数据加载
// =============================================

// 加载最新消息：notify=false 用于切回标签页的自动刷新（不该弹成功提示）
const loadLatestMessages = async (notify = false) => {
  loading.value = true
  loadError.value = false
  try {
    const res = await pageMessageHistory({ limit: 50 })
    const resultVO = res.data
    if (resultVO && resultVO.data && resultVO.data.length > 0) {
      tableData.value = resultVO.data
      hasMore.value = resultVO.hasMore || false
      lastRowKey.value = resultVO.nextRowKey || ''
      if (notify) ElMessage.success(`加载了 ${tableData.value.length} 条最新消息`)
    } else {
      tableData.value = []
      lastRowKey.value = ''
      hasMore.value = false
      if (notify) ElMessage.warning('暂无消息数据')
    }
  } catch (error) {
    console.error('加载消息失败:', error)
    tableData.value = []
    lastRowKey.value = ''
    hasMore.value = false
    loadError.value = true
  } finally {
    loading.value = false
  }
}

// 搜索
const handleSearch = async () => {
  if (!queryParams.content &&
      !queryParams.fromUserId &&
      !queryParams.toUserId &&
      !queryParams.chatId) {
    ElMessage.warning('请至少输入一个搜索条件（消息内容/会话ID/发送方ID/接收方ID）')
    return
  }

  if (dateRange.value && dateRange.value.length === 2) {
    queryParams.startTime = new Date(dateRange.value[0]!).getTime()
    queryParams.endTime = new Date(dateRange.value[1]!).getTime()
  } else {
    queryParams.startTime = undefined
    queryParams.endTime = undefined
  }

  loading.value = true
  // 搜索结果是另一套数据集：必须清空全局游标，否则「加载更多」会拿旧游标把非命中消息追加进来
  lastRowKey.value = ''
  hasMore.value = false
  loadError.value = false
  try {
    const res = await searchMessages({
      content: queryParams.content || undefined,
      fromUserId: queryParams.fromUserId || undefined,
      toUserId: queryParams.toUserId || undefined,
      chatId: queryParams.chatId || undefined,
      msgStatus: queryParams.msgStatus,
      msgFormat: queryParams.msgFormat,
      withdrawFlag: queryParams.withdrawFlag,
      startTime: queryParams.startTime,
      endTime: queryParams.endTime
    })
    const resultVO = res.data
    if (resultVO && resultVO.data) {
      tableData.value = resultVO.data
      ElMessage.success(`搜索到 ${tableData.value.length} 条消息`)
    } else {
      tableData.value = []
      ElMessage.warning('暂无数据')
    }
  } catch (error) {
    // 失败不保留上一次结果，避免把旧列表当成这次搜索的结果（失败原因由请求拦截器提示）
    console.error('搜索失败:', error)
    tableData.value = []
    loadError.value = true
  } finally {
    loading.value = false
  }
}

// 重置
const handleReset = () => {
  queryParams.content = ''
  queryParams.fromUserId = ''
  queryParams.toUserId = ''
  queryParams.chatId = ''
  queryParams.msgStatus = undefined
  queryParams.msgFormat = undefined
  queryParams.withdrawFlag = undefined
  queryParams.startTime = undefined
  queryParams.endTime = undefined
  dateRange.value = []
  loadLatestMessages(true)
}

// 加载更多（游标分页：携带 lastRowKey 翻页）
const loadMore = async () => {
  if (!lastRowKey.value) return
  loading.value = true
  try {
    const res = await pageMessageHistory({ limit: 50, lastRowKey: lastRowKey.value })
    const resultVO = res.data
    if (resultVO && resultVO.data) {
      tableData.value = [...tableData.value, ...resultVO.data]
      hasMore.value = resultVO.hasMore || false
      lastRowKey.value = resultVO.nextRowKey || ''
    }
  } catch (error) {
    console.error('加载更多失败:', error)
  } finally {
    loading.value = false
  }
}

// 查看详情
const handleViewDetail = (row: Message) => {
  currentMessage.value = row
  detailDialogVisible.value = true
}

// 查看会话
const handleViewChat = async (row: Message) => {
  queryParams.chatId = row.chatId
  queryParams.fromUserId = ''
  queryParams.toUserId = ''
  // 切到单会话视图后，全局游标失效：不清空会把「加载更多」的历史又叠加上来
  lastRowKey.value = ''
  hasMore.value = false
  loadError.value = false

  loading.value = true
  try {
    const res = await getMessagesByChatId(row.chatId, 100)
    const resultVO = res.data
    if (resultVO && resultVO.data) {
      tableData.value = resultVO.data
      ElMessage.success(`会话 ${row.chatId} 共 ${tableData.value.length} 条消息`)
    } else {
      tableData.value = []
    }
  } catch (error) {
    // 失败不保留上一次的数据，避免把旧结果当成这次查询的结果（失败原因由请求拦截器提示）
    console.error('查询会话消息失败:', error)
    tableData.value = []
    loadError.value = true
  } finally {
    loading.value = false
  }
}

// 切回标签页时只在「没有搜索条件、也停在全局视图」时刷新；
// 否则会把用户正在看的结果静默替换成最新消息（复核 P2-2）
const hasActiveCondition = () =>
  !!queryParams.content ||
  !!queryParams.fromUserId ||
  !!queryParams.toUserId ||
  !!queryParams.chatId ||
  queryParams.msgStatus != null ||
  queryParams.msgFormat != null ||
  queryParams.withdrawFlag != null

useRefreshOnActivate(() => {
  if (!hasActiveCondition()) loadLatestMessages()
})
</script>

<style scoped>
.message-list {
  display: flex;
  flex-direction: column;
  gap: 16px;
}

.search-card {
  padding: 12px;
}

.search-card :deep(.el-form-item) {
  margin-bottom: 0;
}

.table-card {
  flex: 1;
}

.card-header {
  display: flex;
  justify-content: space-between;
  align-items: center;
}

.msg-content-cell {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}

.format-tag {
  flex-shrink: 0;
}

.content-preview {
  flex: 1;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  display: flex;
  align-items: center;
  gap: 4px;
  min-width: 0;
}

.text-content {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.system-msg {
  color: #909399;
  font-style: italic;
}

.recall-msg {
  color: #c0c4cc;
}

.media-info {
  display: flex;
  align-items: center;
  gap: 6px;
  color: #606266;
}

.media-link {
  color: #409eff;
  text-decoration: none;
  font-size: 12px;
  flex-shrink: 0;
}

.media-link:hover {
  text-decoration: underline;
}

.file-size {
  color: #909399;
  font-size: 12px;
}

.image-preview {
  display: inline-flex;
  align-items: center;
}

.load-more {
  margin-top: 16px;
  text-align: center;
}

/* 详情弹窗样式 */
.detail-content {
  max-height: 200px;
  overflow-y: auto;
  word-break: break-all;
  white-space: pre-wrap;
  padding: 8px;
  background: #f5f7fa;
  border-radius: 4px;
}

.detail-media {
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.raw-json {
  font-size: 12px;
  color: #909399;
  max-height: 80px;
}

.location-detail {
  padding: 12px;
  background: #f0f9eb;
  border-radius: 8px;
  border-left: 4px solid #67c23a;
}

.location-detail p {
  margin: 4px 0;
}

.latlng {
  font-size: 12px;
  color: #909399;
}

.map-link {
  color: #409eff;
  text-decoration: none;
  font-size: 13px;
}

.file-detail {
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 12px;
  background: #f5f7fa;
  border-radius: 8px;
}

.file-info {
  flex: 1;
}

.file-name {
  font-weight: 600;
  margin: 0 0 4px 0;
  word-break: break-all;
}

.file-meta {
  font-size: 12px;
  color: #909399;
  margin: 0 0 8px 0;
}

.download-btn a {
  text-decoration: none;
}
</style>
