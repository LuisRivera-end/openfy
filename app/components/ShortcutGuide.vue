<script setup lang="ts">
import { MAC_SHORTCUT_GUIDE, isMacDesktop, SHORTCUT_GUIDE, SHORTCUT_SEEK_SECONDS } from '../../shared/utils/shortcuts'
const { t } = useI18n()
const mac = ref(false)
onMounted(() => { mac.value = isMacDesktop(navigator.platform, navigator.maxTouchPoints) })
const items = computed(() => SHORTCUT_GUIDE.map((item, index) => {
  const keys = t(`shortcuts.i${index}Keys`)
  const binding = mac.value && MAC_SHORTCUT_GUIDE.find(entry => entry.label === item.label)
  return {
  keys: binding ? keys.includes(' · ') && binding.keys.includes('botón')
    ? binding.keys.split(' · ')[0] + keys.slice(keys.indexOf(' · ')) : index === 0 ? keys : binding.keys : keys,
  label: t(`shortcuts.i${index}Label`, { seconds: SHORTCUT_SEEK_SECONDS }),
  }
}))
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
