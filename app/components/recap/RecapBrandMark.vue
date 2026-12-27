<script setup lang="ts">
withDefaults(defineProps<{ accent?: string }>(), { accent: '#c8b9f5' })
</script>

<template>
  <svg viewBox="0 0 512 512" aria-hidden="true">
    <rect width="512" height="512" rx="112" fill="#09090b" />
    <circle cx="256" cy="256" r="155" :fill="accent" />
    <circle cx="256" cy="256" r="91" fill="none" stroke="#09090b" stroke-width="18" />
    <circle cx="256" cy="256" r="29" fill="#09090b" />
    <path d="M304 161v111" :stroke="accent" stroke-width="33" stroke-linecap="round" />
  </svg>
</template>
