<script setup lang="ts">
import type { AlertSeverity } from '../../shared/utils/alerts'

/** The one alert on screen: the last operation, or why the current song stopped. */
defineProps<{ embedded?: boolean }>()
const { t } = useI18n()
const alerts = useAlertsStore()
const player = usePlayerStore()
const icons: Record<AlertSeverity, string> = { error: 'alert', warning: 'alert', success: 'check', info: 'info' }
const shown = computed(() => alerts.current ?? (player.message ? {
  severity: (player.recoveryNotice ? 'warning' : 'error') as AlertSeverity,
  text: player.message,
  action: player.canRetry ? { label: t('common.retry') } : undefined,
} : null))
// What stopped the song is newer than any confirmation still on screen.
watch(() => player.message, message => { if (message) alerts.dismiss() })
function act() { if (alerts.current) alerts.act(); else player.toggle() }
function close() { if (alerts.current) alerts.dismiss(); else player.dismissMessage() }
</script>

<template>
  <!-- The region exists before its content, so screen readers announce each alert. -->
  <div class="alert-region" :class="{ 'in-immersive': embedded }" role="status" aria-live="polite">
    <Transition name="notice">
      <div v-if="shown" class="notice alert-notice" :class="shown.severity" @pointerenter="alerts.hold" @pointerleave="alerts.resume" @focusin="alerts.hold" @focusout="alerts.resume">
        <OIcon :name="icons[shown.severity]" :size="18" aria-hidden="true" />
        <span>{{ shown.text }}</span>
        <button v-if="shown.action" type="button" @click="act">{{ shown.action.label }}</button>
        <button type="button" class="icon-button" :aria-label="t('connection.closeNotice')" @click="close"><OIcon name="close" :size="17" /></button>
      </div>
    </Transition>
  </div>
</template>
