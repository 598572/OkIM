import { defineConfig } from 'vitest/config'
import vue from '@vitejs/plugin-vue'
import { resolve } from 'path'

// https://vite.dev/config/
export default defineConfig(({ mode }: { mode: string }) => {
  // 根据不同的 mode 设置不同的代理目标
  const proxyTarget = mode === 'development.remote'
    ? 'http://47.93.209.60:8092'    // 远程服务器（生产，打磨验收禁止使用）
    : mode === 'development.test'
      ? 'http://192.168.1.131:8084' // 测试环境 im-console（131）
      : 'http://localhost:8084'     // 本地后端服务

  // 文件/头像接口属 im-business（im-console 无 /api/file 路由）：
  // 只有测试环境模式补一条 /im-business 代理，走网关拿到与客户端一致的访问形态
  const fileProxy: Record<string, { target: string; changeOrigin: boolean }> =
    mode === 'development.test'
      ? { '/im-business': { target: 'http://192.168.1.131:8081', changeOrigin: true } }
      : {}

  return {
    plugins: [vue()],
    resolve: {
      alias: {
        '@': resolve(__dirname, 'src')
      }
    },
    server: {
      port: 3000,
      host: true,
      open: true,
      proxy: {
        '/api': {
          target: proxyTarget,
          changeOrigin: true,
          // 不重写路径，保持 /api 前缀
          // 本地: /api/xxx -> localhost:8084/api/xxx
          // 测试: /api/xxx -> 192.168.1.131:8084/api/xxx
          // 远程: /api/xxx -> 47.93.209.60:8092/api/xxx
        },
        ...fileProxy
      }
    },
    build: {
      outDir: 'dist',
      sourcemap: false,
      chunkSizeWarningLimit: 2000,
      rollupOptions: {
        output: {
          manualChunks: {
            'element-plus': ['element-plus'],
            'echarts': ['echarts'],
            'vue-vendor': ['vue', 'vue-router', 'pinia']
          }
        }
      }
    },
    test: {
      environment: 'happy-dom',
      globals: false,
      setupFiles: ['./src/test/setup.ts']
    }
  }
})
