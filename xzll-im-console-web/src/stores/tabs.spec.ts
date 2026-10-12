import { describe, it, expect, beforeEach } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'
import { useTabsStore } from './tabs'
import type { Tab } from './tabs'

const makeTab = (path: string, title?: string): Tab => ({
  path,
  title: title || path,
  name: path,
  closable: true
})

describe('tabs store', () => {
  beforeEach(() => {
    setActivePinia(createPinia())
  })

  describe('addTab', () => {
    it('添加新标签并激活', () => {
      const store = useTabsStore()
      store.addTab(makeTab('/a'))
      expect(store.tabs).toHaveLength(1)
      expect(store.tabs[0]!.path).toBe('/a')
      expect(store.activeTab).toBe('/a')
    })

    it('相同 path 去重，不重复添加', () => {
      const store = useTabsStore()
      store.addTab(makeTab('/a', 'A'))
      store.addTab(makeTab('/b', 'B'))
      store.addTab(makeTab('/a', 'A-新标题'))
      expect(store.tabs).toHaveLength(2)
      // 去重不覆盖已有标题，但 activeTab 更新为最新点击的 path
      expect(store.tabs[0]!.title).toBe('A')
      expect(store.activeTab).toBe('/a')
    })
  })

  describe('removeTab', () => {
    it('删除非激活标签时不影响 activeTab', () => {
      const store = useTabsStore()
      store.addTab(makeTab('/a'))
      store.addTab(makeTab('/b'))
      store.addTab(makeTab('/c'))
      store.setActiveTab('/b')

      store.removeTab('/a')
      expect(store.tabs.map(t => t.path)).toEqual(['/b', '/c'])
      expect(store.activeTab).toBe('/b')
    })

    it('删除激活标签时激活右侧邻居', () => {
      const store = useTabsStore()
      store.addTab(makeTab('/a'))
      store.addTab(makeTab('/b'))
      store.addTab(makeTab('/c'))
      store.setActiveTab('/b')

      store.removeTab('/b')
      expect(store.tabs.map(t => t.path)).toEqual(['/a', '/c'])
      expect(store.activeTab).toBe('/c')
    })

    it('删除激活标签且无右侧时激活左侧邻居', () => {
      const store = useTabsStore()
      store.addTab(makeTab('/a'))
      store.addTab(makeTab('/b'))
      store.setActiveTab('/b')

      store.removeTab('/b')
      expect(store.tabs.map(t => t.path)).toEqual(['/a'])
      expect(store.activeTab).toBe('/a')
    })

    it('删除唯一标签时 activeTab 清空', () => {
      const store = useTabsStore()
      store.addTab(makeTab('/a'))

      store.removeTab('/a')
      expect(store.tabs).toHaveLength(0)
      expect(store.activeTab).toBe('')
    })

    it('删除不存在的 path 无副作用', () => {
      const store = useTabsStore()
      store.addTab(makeTab('/a'))
      store.setActiveTab('/a')

      store.removeTab('/not-exist')
      expect(store.tabs).toHaveLength(1)
      expect(store.activeTab).toBe('/a')
    })
  })

  describe('closeOtherTabs', () => {
    it('只保留目标标签并激活', () => {
      const store = useTabsStore()
      store.addTab(makeTab('/a'))
      store.addTab(makeTab('/b'))
      store.addTab(makeTab('/c'))

      store.closeOtherTabs('/b')
      expect(store.tabs.map(t => t.path)).toEqual(['/b'])
      expect(store.activeTab).toBe('/b')
    })
  })

  describe('closeAllTabs', () => {
    it('清空所有标签和激活态', () => {
      const store = useTabsStore()
      store.addTab(makeTab('/a'))
      store.addTab(makeTab('/b'))

      store.closeAllTabs()
      expect(store.tabs).toHaveLength(0)
      expect(store.activeTab).toBe('')
    })
  })

  describe('closeLeftTabs', () => {
    it('保留目标及其右侧标签', () => {
      const store = useTabsStore()
      store.addTab(makeTab('/a'))
      store.addTab(makeTab('/b'))
      store.addTab(makeTab('/c'))
      store.addTab(makeTab('/d'))

      store.closeLeftTabs('/c')
      expect(store.tabs.map(t => t.path)).toEqual(['/c', '/d'])
    })

    it('目标是第一个标签时不变', () => {
      const store = useTabsStore()
      store.addTab(makeTab('/a'))
      store.addTab(makeTab('/b'))

      store.closeLeftTabs('/a')
      expect(store.tabs.map(t => t.path)).toEqual(['/a', '/b'])
    })
  })

  describe('closeRightTabs', () => {
    it('保留目标及其左侧标签', () => {
      const store = useTabsStore()
      store.addTab(makeTab('/a'))
      store.addTab(makeTab('/b'))
      store.addTab(makeTab('/c'))
      store.addTab(makeTab('/d'))

      store.closeRightTabs('/b')
      expect(store.tabs.map(t => t.path)).toEqual(['/a', '/b'])
    })

    it('目标是最后一个标签时不变', () => {
      const store = useTabsStore()
      store.addTab(makeTab('/a'))
      store.addTab(makeTab('/b'))

      store.closeRightTabs('/b')
      expect(store.tabs.map(t => t.path)).toEqual(['/a', '/b'])
    })
  })

  describe('setActiveTab', () => {
    it('设置当前激活标签', () => {
      const store = useTabsStore()
      store.addTab(makeTab('/a'))
      store.addTab(makeTab('/b'))

      store.setActiveTab('/a')
      expect(store.activeTab).toBe('/a')
    })
  })
})
