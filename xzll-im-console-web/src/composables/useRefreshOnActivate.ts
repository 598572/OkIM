import { onActivated, onMounted } from 'vue'

/** 首次挂载只加载一次，之后从 keep-alive 恢复时再刷新。 */
export function useRefreshOnActivate(refresh: () => void | Promise<void>): void {
  let hasActivated = false

  onMounted(() => {
    void refresh()
  })

  onActivated(() => {
    if (hasActivated) {
      void refresh()
    }
    hasActivated = true
  })
}
