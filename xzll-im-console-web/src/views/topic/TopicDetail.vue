<template>
  <div class="topic-detail">
    <el-card v-loading="loading" shadow="never">
      <template #header>
        <div class="card-header">
          <span>话题详情</span>
          <el-button type="primary" link icon="ArrowLeft" @click="$router.back()">
            返回列表
          </el-button>
        </div>
      </template>

      <el-empty v-if="invalidId" description="话题参数无效，请从列表进入">
        <el-button type="primary" @click="$router.back()">返回列表</el-button>
      </el-empty>

      <el-empty v-else-if="notFound" description="话题不存在或已被删除">
        <el-button type="primary" @click="$router.back()">返回列表</el-button>
      </el-empty>

      <!-- 后端对「话题不存在」与「查询失败」返回同一文案，前端无法区分，故合并为一个可重试的失败态 -->
      <el-empty v-else-if="loadError" description="话题不存在或加载失败，请检查网络后重试">
        <el-button type="primary" @click="loadDetail">重试</el-button>
        <el-button @click="$router.back()">返回列表</el-button>
      </el-empty>

      <template v-else>
        <div class="topic-profile">
          <el-image
            v-if="topic.coverUrl"
            :src="topic.coverUrl"
            :preview-src-list="[topic.coverUrl]"
            preview-teleported
            fit="cover"
            style="width: 80px; height: 80px; border-radius: 6px"
          />
          <el-avatar v-else :size="80">{{ firstChar(topic.title) }}</el-avatar>
          <h2>{{ topic.title || '-' }}</h2>
        </div>

        <el-descriptions :column="2" border>
          <el-descriptions-item label="ID">{{ topic.id ?? '-' }}</el-descriptions-item>
          <el-descriptions-item label="话题名">{{ topic.title || '-' }}</el-descriptions-item>
          <el-descriptions-item label="描述">
            {{ topic.description || '-' }}
          </el-descriptions-item>
          <el-descriptions-item label="帖子数">{{ topic.postCount ?? '-' }}</el-descriptions-item>
          <el-descriptions-item label="状态">
            <el-tag :type="topic.status === 1 ? 'success' : 'info'" size="small">
              {{ topic.statusDesc || (topic.status === 1 ? '上架' : '下架') }}
            </el-tag>
          </el-descriptions-item>
          <el-descriptions-item label="开始日期">{{ topic.startDate || '-' }}</el-descriptions-item>
          <el-descriptions-item label="结束日期">{{ topic.endDate || '-' }}</el-descriptions-item>
          <el-descriptions-item label="创建时间">{{ topic.createdAt || '-' }}</el-descriptions-item>
        </el-descriptions>
      </template>
    </el-card>
  </div>
</template>

<script setup lang="ts">
import { ref, onMounted } from 'vue'
import { useRoute } from 'vue-router'
import { getTopicDetail } from '@/api'
import type { Topic } from '@/types'

const route = useRoute()
const topicId = Number(route.params.id)

const loading = ref(false)
const notFound = ref(false)
const loadError = ref(false)
const invalidId = ref(!Number.isFinite(topicId))
const topic = ref<Partial<Topic>>({})

const firstChar = (name?: string) => (name ? name.charAt(0).toUpperCase() : '')

const loadDetail = async () => {
  // 非法 id 直接给参数错误态，不发出 /topic/NaN 这类无效请求
  if (invalidId.value) return
  loading.value = true
  loadError.value = false
  notFound.value = false
  try {
    const res = await getTopicDetail(topicId)
    if (res.data && res.data.id) {
      topic.value = res.data
    } else {
      notFound.value = true
    }
  } catch (error) {
    console.error('加载话题详情失败:', error)
    loadError.value = true
  } finally {
    loading.value = false
  }
}

onMounted(() => {
  loadDetail()
})
</script>

<style scoped>
.topic-detail {
  max-width: 1200px;
}

.card-header {
  display: flex;
  justify-content: space-between;
  align-items: center;
}

.topic-profile {
  display: flex;
  align-items: center;
  gap: 16px;
  margin-bottom: 16px;
}

.topic-profile h2 {
  margin: 0;
  font-size: 20px;
  color: #303133;
}
</style>
