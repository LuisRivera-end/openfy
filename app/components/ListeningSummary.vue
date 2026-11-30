<script setup lang="ts">
import type { ListeningStats } from '../../shared/types/telemetry'
defineProps<{ summary: ListeningStats | null }>()
const { t, locale } = useI18n()
const telemetry = useTelemetryStore()
</script>
<template>
  <div class="listening-summary">
    <div class="listening-numbers"><div><strong>{{ Math.floor((summary?.listenedMs || 0) / 60000).toLocaleString(locale) }}</strong><span>{{ t('mostPlayed.minutesListenedLabel') }}</span></div><div><strong>{{ (summary?.plays || 0).toLocaleString(locale) }}</strong><span>{{ t('mostPlayed.playsLabel') }}</span></div></div>
    <p v-if="telemetry.pending" class="muted small" role="status">{{ t('mostPlayed.pendingSync') }}</p>
    <p v-if="telemetry.error" class="muted small" role="status">{{ telemetry.error }}</p>
  </div>
</template>
