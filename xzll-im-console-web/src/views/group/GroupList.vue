<template>
  <div class="group-list">
    <!-- 搜索表单 -->
    <el-card shadow="never" class="search-card">
      <el-form :model="queryParams" inline>
        <el-form-item label="关键词">
          <el-input
            v-model="queryParams.keyword"
            placeholder="群ID/群名"
            clearable
            style="width: 200px"
            @keyup.enter="handleSearch"
          />
        </el-form-item>
        <el-form-item label="状态">
          <el-select v-model="queryParams.status" placeholder="全部" clearable style="width: 120px">
            <el-option label="正常" :value="1" />
            <el-option label="已解散" :value="2" />
          </el-select>
        </el-form-item>
        <el-form-item>
          <el-button type="primary" icon="Search" @click="handleSearch">搜索</el-button>
          <el-button icon="Refresh" @click="handleReset">重置</el-button>
        </el-form-item>
      </el-form>
    </el-card>

    <!-- 数据表格 -->
    <el-card shadow="never" class="table-card">
      <el-table
        v-loading="loading"
        :data="tableData"
        stripe
        border
        style="width: 100%"
      >
        <el-table-column prop="groupId" label="群ID" width="180" show-overflow-tooltip />
        <el-table-column prop="groupName" label="群名" min-width="160" show-overflow-tooltip />
        <el-table-column prop="ownerName" label="群主" width="120" show-overflow-tooltip />
        <el-table-column prop="currentCount" label="成员数" width="90" align="center" />
        <el-table-column label="状态" width="100" align="center">
          <template #default="{ row }">
            <el-tag :type="row.status === 1 ? 'success' : 'info'" size="small">
              {{ row.statusDesc || (row.status === 1 ? '正常' : '已解散') }}
            </el-tag>
          </template>
        </el-table-column>
        <el-table-column prop="createTime" label="创建时间" width="180" />
        <el-table-column label="操作" width="160" fixed="right">
          <template #default="{ row }">
            <el-button type="primary" link size="small" @click="handleDetail(row)">
              详情
            </el-button>
            <el-button
              v-if="row.status === 1"
              type="danger"
              link
              size="small"
              @click="handleDissolve(row)"
            >
              解散
            </el-button>
          </template>
        </el-table-column>
      </el-table>

      <!-- 分页 -->
      <div class="pagination-container">
        <el-pagination
          v-model:current-page="queryParams.current"
          v-model:page-size="queryParams.size"
          :page-sizes="[10, 20, 50, 100]"
          :total="total"
          layout="total, sizes, prev, pager, next, jumper"
          @size-change="loadData"
          @current-change="loadData"
        />
      </div>
    </el-card>
  </div>
</template>

<script setup lang="ts">
import { ref, reactive } from 'vue'
import { useRouter } from 'vue-router'
import { ElMessage } from 'element-plus'
import { pageGroupList } from '@/api'
import type { Group, GroupQueryParams } from '@/types'
import { useRefreshOnActivate } from '@/composables/useRefreshOnActivate'
import { confirmAndDissolveGroup } from './dissolve'

const router = useRouter()
const loading = ref(false)
const tableData = ref<Group[]>([])
const total = ref(0)

const queryParams = reactive<GroupQueryParams>({
  current: 1,
  size: 10,
  keyword: '',
  status: undefined
})

useRefreshOnActivate(() => loadData())

const loadData = async () => {
  loading.value = true
  try {
    const res = await pageGroupList(queryParams)
    tableData.value = res.data?.records || []
    total.value = res.data?.total || 0
  } catch (error) {
    console.error('加载群列表失败:', error)
    ElMessage.error('加载群列表失败')
  } finally {
    loading.value = false
  }
}

const handleSearch = () => {
  queryParams.current = 1
  loadData()
}

const handleReset = () => {
  queryParams.keyword = ''
  queryParams.status = undefined
  queryParams.current = 1
  loadData()
}

const handleDetail = (row: Group) => {
  router.push(`/group/detail/${row.groupId}`)
}

const handleDissolve = async (row: Group) => {
  const done = await confirmAndDissolveGroup(row)
  if (done) loadData()
}
</script>

<style scoped>
.group-list {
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

.pagination-container {
  margin-top: 16px;
  display: flex;
  justify-content: flex-end;
}
</style>
