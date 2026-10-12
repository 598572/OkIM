<template>
  <div class="notice-list-container">
    <el-card>
      <template #header>
        <div class="card-header">
          <span>系统公告管理</span>
          <el-button type="primary" @click="handleAdd">新建公告</el-button>
        </div>
      </template>

      <!-- 搜索表单 -->
      <el-form :inline="true" :model="queryForm" class="search-form">
        <el-form-item label="状态">
          <el-select v-model="queryForm.status" placeholder="全部" clearable>
            <el-option label="草稿" :value="0" />
            <el-option label="已发布" :value="1" />
            <el-option label="已撤回" :value="2" />
          </el-select>
        </el-form-item>
        <el-form-item>
          <el-button type="primary" @click="handleQuery">查询</el-button>
        </el-form-item>
      </el-form>

      <!-- 数据表格 -->
      <el-table :data="tableData" border v-loading="loading">
        <el-table-column prop="title" label="公告标题" min-width="200" />
        <el-table-column prop="noticeType" label="公告类型" width="120">
          <template #default="{ row }">
            <el-tag v-if="row.noticeType === 1" type="primary">系统公告</el-tag>
            <el-tag v-else-if="row.noticeType === 2" type="warning">维护通知</el-tag>
            <el-tag v-else type="success">活动通知</el-tag>
          </template>
        </el-table-column>
        <el-table-column prop="status" label="状态" width="100">
          <template #default="{ row }">
            <el-tag v-if="row.status === 0" type="info">草稿</el-tag>
            <el-tag v-else-if="row.status === 1" type="success">已发布</el-tag>
            <el-tag v-else type="danger">已撤回</el-tag>
          </template>
        </el-table-column>
        <el-table-column prop="publishTime" label="发布时间" width="180" />
        <el-table-column prop="createTime" label="创建时间" width="180" />
        <el-table-column label="操作" width="320" fixed="right">
          <template #default="{ row }">
            <el-button size="small" @click="handleView(row)">查看</el-button>
            <!-- 草稿与已撤回可编辑：此前只对草稿开放，撤回后既不能改也不能再发布，只能删了重建；
                 已发布仍只提供撤回（服务端允许改标题/内容，是否放开由产品决定） -->
            <el-button
              v-if="row.status === 0 || row.status === 2"
              size="small"
              @click="handleEdit(row)"
            >
              编辑
            </el-button>
            <el-button
              v-if="row.status === 0"
              type="primary"
              size="small"
              @click="handlePublish(row)"
            >
              发布
            </el-button>
            <el-button
              v-if="row.status === 1"
              type="warning"
              size="small"
              @click="handleRevoke(row)"
            >
              撤回
            </el-button>
            <el-button type="danger" size="small" @click="handleDelete(row)">删除</el-button>
          </template>
        </el-table-column>
      </el-table>

      <!-- 分页 -->
      <el-pagination
        v-model:current-page="pagination.current"
        v-model:page-size="pagination.size"
        :page-sizes="[10, 20, 50]"
        :total="pagination.total"
        layout="total, sizes, prev, pager, next, jumper"
        @size-change="fetchData"
        @current-change="fetchData"
      />
    </el-card>

    <!-- 公告编辑对话框 -->
    <el-dialog v-model="dialogVisible" :title="isEdit ? '编辑公告' : '新建公告'" width="700px">
      <el-form :model="form" label-width="100px">
        <el-form-item label="公告标题" required>
          <el-input v-model="form.title" placeholder="请输入公告标题" />
        </el-form-item>
        <el-form-item label="公告类型" required>
          <el-radio-group v-model="form.noticeType">
            <el-radio :value="1">系统公告</el-radio>
            <el-radio :value="2">维护通知</el-radio>
            <el-radio :value="3">活动通知</el-radio>
          </el-radio-group>
        </el-form-item>
        <el-form-item label="公告内容" required>
          <el-input v-model="form.content" type="textarea" :rows="6" />
        </el-form-item>
      </el-form>
      <template #footer>
        <el-button @click="dialogVisible = false">取消</el-button>
        <el-button type="primary" :loading="submitting" @click="handleSubmit">提交</el-button>
      </template>
    </el-dialog>
  </div>
</template>

<script setup lang="ts">
import { ref, reactive } from 'vue'
import { ElMessage, ElMessageBox } from 'element-plus'
import { pageNoticeList, createNotice, updateNotice, publishNotice, revokeNotice, deleteNotice } from '../../api'
import { useRefreshOnActivate } from '@/composables/useRefreshOnActivate'

const loading = ref(false)
const tableData = ref([])
const dialogVisible = ref(false)
const submitting = ref(false)
const isEdit = ref(false)

const queryForm = reactive({
  status: null as number | null
})

const pagination = reactive({
  current: 1,
  size: 10,
  total: 0
})

const form = reactive({
  id: null as number | null,
  title: '',
  noticeType: 1,
  content: ''
})

useRefreshOnActivate(() => fetchData())

async function fetchData() {
  loading.value = true
  try {
    const res = await pageNoticeList({
      current: pagination.current,
      size: pagination.size,
      status: queryForm.status ?? undefined
    })
    tableData.value = res.data?.records || []
    pagination.total = res.data?.total || 0
  } catch (error) {
    console.error('加载公告列表失败:', error)
    ElMessage.error('加载公告列表失败')
  } finally {
    loading.value = false
  }
}

function handleQuery() {
  pagination.current = 1
  fetchData()
}

function handleAdd() {
  isEdit.value = false
  Object.assign(form, {
    id: null,
    title: '',
    noticeType: 1,
    content: ''
  })
  dialogVisible.value = true
}

function handleEdit(row: any) {
  isEdit.value = true
  Object.assign(form, {
    id: row.id,
    title: row.title,
    noticeType: row.noticeType,
    content: row.content
  })
  dialogVisible.value = true
}

function handleView(row: any) {
  ElMessageBox.alert(row.content, row.title, {
    dangerouslyUseHTMLString: false
  })
}

async function handlePublish(row: any) {
  try {
    await ElMessageBox.confirm('确认发布该公告吗？', '提示', {
      type: 'warning'
    })
    await publishNotice(row.id)
    ElMessage.success('发布成功')
    fetchData()
  } catch (error: any) {
    if (error !== 'cancel') {
      console.error('发布公告失败:', error)
      ElMessage.error('发布公告失败')
    }
  }
}

async function handleRevoke(row: any) {
  try {
    await ElMessageBox.confirm('确认撤回该公告吗？', '提示', {
      type: 'warning'
    })
    await revokeNotice(row.id)
    ElMessage.success('撤回成功')
    fetchData()
  } catch (error: any) {
    if (error !== 'cancel') {
      console.error('撤回公告失败:', error)
      ElMessage.error('撤回公告失败')
    }
  }
}

async function handleDelete(row: any) {
  try {
    await ElMessageBox.confirm(`确认删除公告「${row.title}」吗？删除后不可恢复`, '提示', {
      type: 'warning'
    })
    await deleteNotice(row.id)
    ElMessage.success('删除成功')
    fetchData()
  } catch (error: any) {
    if (error !== 'cancel') {
      console.error('删除公告失败:', error)
      ElMessage.error('删除公告失败')
    }
  }
}

async function handleSubmit() {
  if (!form.title?.trim()) {
    ElMessage.warning('请输入公告标题')
    return
  }
  if (!form.content?.trim()) {
    ElMessage.warning('请输入公告内容')
    return
  }

  submitting.value = true
  try {
    if (isEdit.value && form.id != null) {
      await updateNotice(form.id, {
        title: form.title,
        content: form.content,
        noticeType: form.noticeType
      })
      ElMessage.success('更新成功')
    } else {
      await createNotice({
        title: form.title,
        content: form.content,
        noticeType: form.noticeType
      })
      ElMessage.success('创建成功')
    }
    dialogVisible.value = false
    fetchData()
  } catch (error) {
    console.error('保存公告失败:', error)
  } finally {
    submitting.value = false
  }
}
</script>

<style scoped>
.notice-list-container {
  padding: 20px;
}

.card-header {
  display: flex;
  justify-content: space-between;
  align-items: center;
}

.search-form {
  margin-bottom: 20px;
}

.el-pagination {
  margin-top: 20px;
  justify-content: flex-end;
}
</style>
