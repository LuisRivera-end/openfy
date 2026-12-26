<script setup lang="ts">
import { sceneStill, SCENES_STUDIO_PRESETS } from '../lib/scenes-palette'

defineProps<{ live?: boolean }>()
const appearance = useAppearanceStore()
const { t } = useI18n()
</script>

<template>
  <div class="scenes-presets">
    <div class="scene-presets-heading">
      <strong>{{ t('player.scenesStudio.presetsTitle') }}</strong>
      <button type="button" class="scene-reset" :data-testid="live ? 'popover-studio-reset' : 'scenes-studio-reset'" @click="appearance.resetScenesStudio()">
        <OIcon name="refresh" :size="13" />{{ t('player.scenesStudio.reset') }}
      </button>
    </div>
    <div class="scene-presets-grid">
      <button
        v-for="preset in SCENES_STUDIO_PRESETS" :key="preset.id" type="button" class="scene-tile"
        :aria-pressed="appearance.activeScenesStudioPreset === preset.id"
        :data-testid="(live ? 'popover' : 'studio') + '-preset-' + preset.id"
        :title="t('player.scenesStudio.presets.' + preset.id + '.desc')"
        @click="appearance.applyScenesStudioPreset(preset.id)"
      >
        <img :src="sceneStill(preset.id, appearance.scenes3D)" alt="" draggable="false">
        <span>{{ t('player.scenesStudio.presets.' + preset.id + '.name') }}</span>
        <i v-if="appearance.activeScenesStudioPreset === preset.id" class="scene-mark"><OIcon name="check" :size="12" /></i>
      </button>
    </div>
  </div>
</template>
