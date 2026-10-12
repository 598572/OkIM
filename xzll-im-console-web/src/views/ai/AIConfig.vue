<template>
  <div class="ai-config-container">
    <el-card v-loading="configLoading">
      <template #header>
        <div class="card-header">
          <span>AI配置中心</span>
          <div>
            <el-button @click="openTest">测试对话</el-button>
            <el-button type="primary" :loading="saving" @click="handleSave">保存配置</el-button>
          </div>
        </div>
      </template>

      <el-form :model="config" label-width="150px">
        <el-divider content-position="left">模型配置</el-divider>

        <el-form-item label="AI模型提供商">
          <el-select v-model="config.provider" placeholder="请选择">
            <el-option label="OpenAI" value="openai" />
            <el-option label="Azure" value="azure" />
            <el-option label="Anthropic" value="anthropic" />
            <el-option label="百度文心" value="baidu" />
            <el-option label="阿里通义" value="ali" />
          </el-select>
        </el-form-item>

        <el-form-item label="模型名称">
          <el-input v-model="config.modelName" placeholder="如：gpt-4" />
        </el-form-item>

        <el-form-item label="API地址">
          <el-input v-model="config.apiUrl" placeholder="API完整URL" />
        </el-form-item>

        <el-form-item label="API密钥">
          <el-input v-model="config.apiKey" type="password" show-password placeholder="请输入API密钥" />
        </el-form-item>

        <el-form-item label="最大Token数">
          <el-input-number v-model="config.maxTokens" :min="100" :max="4000" />
        </el-form-item>

        <el-form-item label="温度参数">
          <el-slider v-model="config.temperature" :min="0" :max="2" :step="0.1" show-input />
          <div class="tip">数值越高，回复越随机；数值越低，回复越确定</div>
        </el-form-item>

        <el-divider content-position="left">系统提示词</el-divider>

        <el-form-item label="系统提示词">
          <el-input
            v-model="config.systemPrompt"
            type="textarea"
            :rows="4"
            placeholder="设置AI的角色和行为方式"
          />
        </el-form-item>

        <el-divider content-position="left">知识库配置</el-divider>

        <el-form-item label="启用知识库">
          <el-switch v-model="config.knowledgeEnabled" />
        </el-form-item>

        <el-form-item label="知识库匹配阈值">
          <el-slider v-model="config.knowledgeThreshold" :min="0" :max="1" :step="0.1" show-input />
        </el-form-item>

        <el-divider content-position="left">高级配置</el-divider>

        <el-form-item label="流式输出">
          <el-switch v-model="config.streamEnabled" />
        </el-form-item>

        <el-form-item label="超时时间（秒）">
          <el-input-number v-model="config.timeout" :min="5" :max="120" />
        </el-form-item>
      </el-form>
    </el-card>

    <!-- 测试对话框 -->
    <el-dialog v-model="testDialogVisible" title="AI对话测试" width="600px">
      <div class="test-area">
        <el-input
          v-model="testMessage"
          type="textarea"
          :rows="4"
          placeholder="输入测试消息..."
        />
        <el-button type="primary" @click="handleTest" :loading="testLoading" style="margin-top: 10px">
          发送测试
        </el-button>
        <div v-if="testResponse" class="test-response">
          <div class="response-label">AI回复：</div>
          <div class="response-content">{{ testResponse }}</div>
        </div>
      </div>
    </el-dialog>
  </div>
</template>

<script setup lang="ts">
import { ref, reactive, onMounted } from 'vue'
import { ElMessage } from 'element-plus'
import { getAiConfigList, updateAiConfig, aiChat } from '../../api'

const config = reactive({
  provider: 'openai',
  modelName: 'gpt-4',
  apiUrl: 'https://api.openai.com/v1/chat/completions',
  apiKey: '',
  maxTokens: 2000,
  temperature: 0.7,
  systemPrompt: '你是一个智能客服助手，请友好、专业地回答用户问题。',
  knowledgeEnabled: true,
  knowledgeThreshold: 0.7,
  streamEnabled: false,
  timeout: 30
})

// 表单字段与后端配置项（configKey / configType）的映射约定，
// key 命名与后端 AiServiceImpl 消费的 ai.model / ai.api.key 保持一致；后端按 key upsert 存储
const FIELD_MAP = [
  { key: 'ai.model.provider', type: 'MODEL', desc: 'AI模型提供商' },
  { key: 'ai.model', type: 'MODEL', desc: '模型名称' },
  { key: 'ai.api.url', type: 'API', desc: 'API地址' },
  { key: 'ai.api.key', type: 'API', desc: 'API密钥' },
  { key: 'ai.api.maxTokens', type: 'API', desc: '最大Token数' },
  { key: 'ai.api.temperature', type: 'API', desc: '温度参数' },
  { key: 'ai.prompt.system', type: 'PROMPT', desc: '系统提示词' },
  { key: 'ai.knowledge.enabled', type: 'CONFIG', desc: '启用知识库' },
  { key: 'ai.knowledge.threshold', type: 'CONFIG', desc: '知识库匹配阈值' },
  { key: 'ai.stream.enabled', type: 'CONFIG', desc: '流式输出' },
  { key: 'ai.timeout', type: 'CONFIG', desc: '超时时间（秒）' }
] as const

interface AiConfigItem {
  configKey: string
  configValue: string
  configType: string
  description: string
  status: number
}

const configLoading = ref(false)
const saving = ref(false)

const testDialogVisible = ref(false)
const testMessage = ref('')
const testResponse = ref('')
const testLoading = ref(false)

// 后端配置列表回填表单（后端只返回 status=1 的启用配置，缺失项用默认值兜底）
function applyConfigToForm(list: AiConfigItem[]) {
  const valueMap = new Map(list.map(item => [item.configKey, item.configValue]))
  const val = (key: string, fallback: string) => valueMap.get(key) ?? fallback
  config.provider = val('ai.model.provider', 'openai')
  config.modelName = val('ai.model', 'gpt-4')
  config.apiUrl = val('ai.api.url', 'https://api.openai.com/v1/chat/completions')
  config.apiKey = val('ai.api.key', '')
  config.maxTokens = Number(val('ai.api.maxTokens', '2000'))
  config.temperature = Number(val('ai.api.temperature', '0.7'))
  config.systemPrompt = val('ai.prompt.system', '你是一个智能客服助手，请友好、专业地回答用户问题。')
  config.knowledgeEnabled = val('ai.knowledge.enabled', 'true') === 'true'
  config.knowledgeThreshold = Number(val('ai.knowledge.threshold', '0.7'))
  config.streamEnabled = val('ai.stream.enabled', 'false') === 'true'
  config.timeout = Number(val('ai.timeout', '30'))
}

// 表单值组装为后端配置项列表
function buildConfigList(): AiConfigItem[] {
  const values: Record<string, string> = {
    'ai.model.provider': config.provider,
    'ai.model': config.modelName,
    'ai.api.url': config.apiUrl,
    'ai.api.key': config.apiKey,
    'ai.api.maxTokens': String(config.maxTokens),
    'ai.api.temperature': String(config.temperature),
    'ai.prompt.system': config.systemPrompt,
    'ai.knowledge.enabled': String(config.knowledgeEnabled),
    'ai.knowledge.threshold': String(config.knowledgeThreshold),
    'ai.stream.enabled': String(config.streamEnabled),
    'ai.timeout': String(config.timeout)
  }
  return FIELD_MAP.map(field => ({
    configKey: field.key,
    configValue: values[field.key] ?? '',
    configType: field.type,
    description: field.desc,
    status: 1
  }))
}

onMounted(async () => {
  configLoading.value = true
  try {
    const res = await getAiConfigList()
    if (res.code === 1 && Array.isArray(res.data)) {
      applyConfigToForm(res.data)
    }
  } catch {
    // 拦截器已弹出真实错误提示，保持默认表单
  } finally {
    configLoading.value = false
  }
})

async function handleSave() {
  saving.value = true
  try {
    for (const item of buildConfigList()) {
      await updateAiConfig(item)
    }
    ElMessage.success('配置已保存')
  } catch {
    // 拦截器已弹出真实错误信息，未保存的配置项保留在表单中
  } finally {
    saving.value = false
  }
}

function openTest() {
  testMessage.value = ''
  testResponse.value = ''
  testDialogVisible.value = true
}

async function handleTest() {
  if (!testMessage.value) {
    ElMessage.warning('请输入测试消息')
    return
  }

  testLoading.value = true
  testResponse.value = ''
  try {
    const res = await aiChat(localStorage.getItem('adminId') || 'admin', testMessage.value)
    testResponse.value = res.data || '（未获取到回复内容）'
  } catch {
    // 拦截器已弹出真实错误提示
  } finally {
    testLoading.value = false
  }
}
</script>

<style scoped>
.ai-config-container {
  padding: 20px;
}

.card-header {
  display: flex;
  justify-content: space-between;
  align-items: center;
}

.tip {
  font-size: 12px;
  color: #909399;
  margin-top: 5px;
}

.test-area {
  padding: 20px;
}

.test-response {
  margin-top: 20px;
  padding: 15px;
  background: #f5f7fa;
  border-radius: 4px;
}

.response-label {
  font-weight: bold;
  margin-bottom: 10px;
}

.response-content {
  line-height: 1.6;
  white-space: pre-wrap;
}
</style>
