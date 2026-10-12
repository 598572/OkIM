<template>
  <div class="group-detail">
    <el-card v-loading="loading" shadow="never">
      <template #header>
        <div class="card-header">
          <span>群详情</span>
          <div class="header-actions">
            <el-button
              v-if="canDissolve"
              type="danger"
              link
              icon="Delete"
              @click="handleDissolve"
            >
              解散群
            </el-button>
            <el-button type="primary" link icon="ArrowLeft" @click="$router.back()">
              返回列表
            </el-button>
          </div>
        </div>
      </template>

      <el-empty v-if="notFound" description="群不存在或已被解散">
        <el-button type="primary" @click="$router.back()">返回列表</el-button>
      </el-empty>

      <!-- 加载失败与「群不存在」区分：失败可重试，不冒充空态 -->
      <el-empty v-else-if="loadError" description="群详情加载失败，请检查网络后重试">
        <el-button type="primary" @click="loadDetail">重试</el-button>
        <el-button @click="$router.back()">返回列表</el-button>
      </el-empty>

      <template v-else>
        <el-tabs v-model="activeTab">
          <!-- 基本信息 -->
          <el-tab-pane label="基本信息" name="basic">
            <div class="group-profile">
              <el-avatar :size="64" :src="resolveAvatarUrl(group.groupAvatar)">
                {{ firstChar(group.groupName) }}
              </el-avatar>
              <h2>{{ group.groupName || '-' }}</h2>
            </div>

            <el-descriptions :column="2" border>
              <el-descriptions-item label="群ID">{{ group.groupId || '-' }}</el-descriptions-item>
              <el-descriptions-item label="群名">{{ group.groupName || '-' }}</el-descriptions-item>
              <el-descriptions-item label="群主">{{ group.ownerName || '-' }}</el-descriptions-item>
              <el-descriptions-item label="群主ID">{{ group.ownerId || '-' }}</el-descriptions-item>
              <el-descriptions-item label="成员数">{{ group.currentCount ?? '-' }}</el-descriptions-item>
              <el-descriptions-item label="成员上限">{{ group.maxMemberCount ?? '-' }}</el-descriptions-item>
              <el-descriptions-item label="群类型">
                {{ group.groupType === 2 ? '企业' : '普通' }}
              </el-descriptions-item>
              <el-descriptions-item label="全员禁言">
                <el-tag :type="group.allMuted ? 'danger' : 'success'" size="small">
                  {{ group.allMuted ? '开启' : '关闭' }}
                </el-tag>
              </el-descriptions-item>
              <el-descriptions-item label="群描述">
                {{ group.groupDesc || group.description || '-' }}
              </el-descriptions-item>
              <el-descriptions-item label="群公告">
                {{ group.notice || group.announcement || '-' }}
              </el-descriptions-item>
              <el-descriptions-item label="创建时间">{{ group.createTime || '-' }}</el-descriptions-item>
            </el-descriptions>
          </el-tab-pane>

          <!-- 成员列表 -->
          <el-tab-pane label="成员列表" name="members">
            <el-table
              v-if="!memberError"
              v-loading="memberLoading"
              :data="memberList"
              stripe
              border
              size="small"
              style="width: 100%"
            >
              <el-table-column prop="userId" label="用户ID" width="180" show-overflow-tooltip />
              <el-table-column label="昵称" min-width="140" show-overflow-tooltip>
                <template #default="{ row }">
                  {{ row.userFullName || row.userName || '-' }}
                </template>
              </el-table-column>
              <el-table-column label="头像" width="80" align="center">
                <template #default="{ row }">
                  <el-avatar :size="36" :src="resolveAvatarUrl(row.headImage)">
                    {{ firstChar(row.userFullName || row.userName) }}
                  </el-avatar>
                </template>
              </el-table-column>
              <el-table-column label="角色" width="100" align="center">
                <template #default="{ row }">
                  <el-tag :type="memberRoleType(row.memberRole)" size="small">
                    {{ row.memberRoleDesc || memberRoleText(row.memberRole) }}
                  </el-tag>
                </template>
              </el-table-column>
              <el-table-column label="禁言态" width="100" align="center">
                <template #default="{ row }">
                  <el-tag :type="row.muteFlag === 1 ? 'danger' : 'success'" size="small">
                    {{ row.muteFlag === 1 ? '已禁言' : '正常' }}
                  </el-tag>
                </template>
              </el-table-column>
              <el-table-column label="加入时间" width="180">
                <template #default="{ row }">
                  {{ formatTs(row.joinTime) }}
                </template>
              </el-table-column>
            </el-table>

            <el-empty v-else description="成员列表加载失败，请检查网络后重试">
              <el-button type="primary" @click="loadMembers">重试</el-button>
            </el-empty>

            <div v-if="!memberError" class="pagination-container">
              <el-pagination
                v-model:current-page="memberQuery.current"
                v-model:page-size="memberQuery.size"
                :page-sizes="[10, 20, 50, 100]"
                :total="memberTotal"
                layout="total, sizes, prev, pager, next, jumper"
                @size-change="loadMembers"
                @current-change="loadMembers"
              />
            </div>
          </el-tab-pane>
        </el-tabs>
      </template>
    </el-card>
  </div>
</template>

<script setup lang="ts">
import { ref, reactive, computed, onMounted } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { getGroupDetail, pageGroupMembers } from '@/api'
import type { Group, GroupMember } from '@/types'
import { resolveAvatarUrl } from '@/utils/fileUrl'
import { formatTs } from './format'
import { confirmAndDissolveGroup } from './dissolve'

// Group 类型未覆盖的详情字段（后端 GroupVO 扩展字段）
interface GroupInfo extends Partial<Group> {
  description?: string
  groupDesc?: string
  notice?: string
  announcement?: string
}

const route = useRoute()
const router = useRouter()
const groupId = route.params.groupId as string

const loading = ref(false)
const notFound = ref(false)
const loadError = ref(false)
const group = ref<GroupInfo>({})
const activeTab = ref('basic')

const memberError = ref(false)
const memberLoading = ref(false)
const memberList = ref<GroupMember[]>([])
const memberTotal = ref(0)
const memberQuery = reactive({ current: 1, size: 10 })

const firstChar = (name?: string) => (name ? name.charAt(0).toUpperCase() : '')

// 已解散的群不再提供解散入口（后端也拒绝 status!=1 的解散）
const canDissolve = computed(() => !notFound.value && !loadError.value && group.value.status === 1)

const handleDissolve = async () => {
  const done = await confirmAndDissolveGroup({
    groupId,
    groupName: group.value.groupName
  })
  if (done) router.push('/group/list')
}

const memberRoleType = (role: number) => {
  if (role === 1) return 'danger'
  if (role === 2) return 'warning'
  return 'info'
}

const memberRoleText = (role: number) => {
  if (role === 1) return '群主'
  if (role === 2) return '管理员'
  return '普通'
}

const loadDetail = async () => {
  loading.value = true
  loadError.value = false
  notFound.value = false
  try {
    const res = await getGroupDetail(groupId)
    if (res.data && res.data.groupId) {
      group.value = res.data as GroupInfo
    } else {
      notFound.value = true
    }
  } catch (error: any) {
    console.error('加载群详情失败:', error)
    // 后端用 code=-200 + msg「群不存在」表达查无此群；其余（网络/服务异常）归失败态，
    // 避免把请求失败显示成「群不存在」这种空结果
    if (error?.message === '群不存在') {
      notFound.value = true
    } else {
      loadError.value = true
    }
  } finally {
    loading.value = false
  }
}

const loadMembers = async () => {
  memberLoading.value = true
  memberError.value = false
  try {
    const res = await pageGroupMembers(groupId, memberQuery)
    memberList.value = res.data?.records || []
    memberTotal.value = res.data?.total || 0
  } catch (error) {
    console.error('加载群成员失败:', error)
    memberError.value = true
  } finally {
    memberLoading.value = false
  }
}

onMounted(() => {
  loadDetail()
  loadMembers()
})
</script>

<style scoped>
.group-detail {
  max-width: 1200px;
}

.card-header {
  display: flex;
  justify-content: space-between;
  align-items: center;
}

.header-actions {
  display: flex;
  align-items: center;
  gap: 8px;
}

.group-profile {
  display: flex;
  align-items: center;
  gap: 16px;
  margin-bottom: 16px;
}

.group-profile h2 {
  margin: 0;
  font-size: 20px;
  color: #303133;
}

.pagination-container {
  margin-top: 16px;
  display: flex;
  justify-content: flex-end;
}
</style>
