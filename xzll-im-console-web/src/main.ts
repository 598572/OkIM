import { createApp } from 'vue'
import { createPinia } from 'pinia'
import ElementPlus from 'element-plus'
import zhCn from 'element-plus/es/locale/lang/zh-cn'
import * as ElementPlusIconsVue from '@element-plus/icons-vue'
import 'element-plus/dist/index.css'
import App from './App.vue'
import router from './router'
import './style.css'
import './styles/index.scss' // 引入自定义样式系统

const app = createApp(App)

// 注册所有图标
for (const [key, component] of Object.entries(ElementPlusIconsVue)) {
  app.component(key, component)
}

app.use(createPinia())
app.use(router)
// 指定中文语言包：否则 MessageBox/分页等组件的默认按钮与文案是英文（OK/Cancel），与管理端中文界面不一致
app.use(ElementPlus, { locale: zhCn })

app.mount('#app')
