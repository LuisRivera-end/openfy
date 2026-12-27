<script setup lang="ts">
const { t } = useI18n()
const appearance = useAppearanceStore()

const themeName = computed(() => t(`settings.personalization.themes.${appearance.theme}.name`))
const previewAria = computed(() => t('settings.personalization.color.preview', { style: themeName.value }))

const dockTabs = computed(() => [
  { id: 'home', icon: 'home', label: t('nav.home'), active: true },
  { id: 'search', icon: 'search', label: t('nav.search'), active: false },
  { id: 'library', icon: 'library', label: t('nav.library'), active: false },
  { id: 'downloads', icon: 'download', label: t('nav.downloads'), active: false },
])
</script>

<template>
  <div class="theme-live-preview" role="img" :aria-label="previewAria">
    <span class="theme-live-preview-label" aria-hidden="true">{{ t('settings.personalization.color.previewChip') }}</span>
    <div class="theme-live-preview-frame" aria-hidden="true">
      <div class="theme-live-preview-player">
        <div class="theme-live-preview-player-row">
          <span class="theme-live-preview-art" />
          <div class="theme-live-preview-meta">
            <strong>{{ t('player.nowPlaying') }}</strong>
            <span>Openfy · {{ themeName }}</span>
          </div>
          <OIcon name="play" :size="15" class="theme-live-preview-control" />
          <OIcon name="next" :size="15" class="theme-live-preview-control" />
        </div>
        <div class="theme-live-preview-track">
          <span class="theme-live-preview-fill" />
        </div>
      </div>
      <div class="theme-live-preview-dock">
        <span
          v-for="tab in dockTabs"
          :key="tab.id"
          class="theme-live-preview-tab"
          :class="{ 'is-active': tab.active }"
        >
          <OIcon :name="tab.icon" :size="15" />
          <span>{{ tab.label }}</span>
        </span>
      </div>
    </div>
  </div>
</template>
