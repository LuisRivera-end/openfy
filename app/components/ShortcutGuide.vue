<script setup lang="ts">
import { MAC_SHORTCUT_GUIDE, isMacDesktop, SHORTCUT_GUIDE, SHORTCUT_SEEK_SECONDS } from '../../shared/utils/shortcuts'
const { t } = useI18n()
const mac = ref(false)
onMounted(() => { mac.value = isMacDesktop(navigator.platform, navigator.maxTouchPoints) })
const items = computed(() => {
  function localized(index: number) {
    return {
      keys: t(`shortcuts.i${index}Keys`),
      label: t(`shortcuts.i${index}Label`, { seconds: SHORTCUT_SEEK_SECONDS }),
    }
  }
  if (!mac.value) return SHORTCUT_GUIDE.map((_, index) => localized(index))
  return MAC_SHORTCUT_GUIDE.flatMap(({ keys, label }) => {
    if (keys === '⌘N') return [{ keys, label: t('collection.createPlaylist') }]
    if (keys === '⌘O') return [{ keys, label: t('home.importMusic') }]
    const index = SHORTCUT_GUIDE.findIndex(item => item.label === label)
    // AppKit's floating panel and the system Settings shortcut are native-only.
    if (index < 0) return []
    const row = localized(index)
    if (index === 0) return [row]
    const separator = row.keys.indexOf(' · ')
    const display = keys.includes('botón') && separator >= 0
      ? keys.split(' · ')[0] + row.keys.slice(separator)
      : keys
    return [{ keys: display, label: row.label }]
  })
})
</script>

<template>
  <section class="settings-panel shortcut-guide" :aria-label="t('shortcuts.title')">
    <p class="shortcut-note">{{ t('shortcuts.note') }}</p>
    <dl>
      <div v-for="item in items" :key="item.keys" class="shortcut-row">
        <dt>{{ item.label }}</dt>
        <dd>
          <template v-for="(group, groupIndex) in item.keys.split(' · ')" :key="group">
            <span v-if="groupIndex" class="shortcut-or">{{ t('shortcuts.or') }}</span>
            <span class="shortcut-keys"><template v-for="(part, partIndex) in group.split(' + ')" :key="part"><span v-if="partIndex" aria-hidden="true">+</span><kbd>{{ part }}</kbd></template></span>
          </template>
        </dd>
      </div>
    </dl>
  </section>
</template>

<style scoped>
.shortcut-note { margin-top: 7px; color: var(--text-subtle); font-size: 12px; line-height: 1.7; }
dl { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 340px), 1fr)); gap: 0 30px; margin-top: 10px; }
.shortcut-row { display: flex; align-items: center; justify-content: space-between; gap: 16px; padding: 10px 0; border-bottom: 1px solid var(--line); }
dt { font-size: 13px; }
dd { display: flex; flex-wrap: wrap; justify-content: flex-end; align-items: center; gap: 6px; color: var(--text-subtle); font-size: 11px; }
.shortcut-keys { display: inline-flex; align-items: center; gap: 4px; }
kbd { min-width: 24px; padding: 3px 7px; border: 1px solid color-mix(in srgb, var(--overlay) 12%, transparent); border-bottom-width: 2px; border-radius: 6px; background: color-mix(in srgb, var(--overlay) 6%, transparent); color: #e4e4e7; font: 600 11px/1.4 inherit; text-align: center; white-space: nowrap; }
</style>
