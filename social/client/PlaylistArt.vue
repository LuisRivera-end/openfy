<script setup lang="ts">
import { computed } from 'vue'
const props = defineProps<{ id: string }>()
// A local sleeve, independent of artwork URLs and private library files.
const hue = computed(() => Array.from(props.id).reduce((value, ch) => (value * 31 + ch.charCodeAt(0)) % 360, 0))
</script>
<template>
  <svg class="of-sleeve" width="52" height="52" viewBox="0 0 100 100" aria-hidden="true">
    <rect width="100" height="100" :fill="'hsl(' + hue + ', 62%, 29%)'"/>
    <circle cx="15" cy="11" r="76" :fill="'hsl(' + ((hue + 42) % 360) + ', 76%, 66%)'"/>
    <circle cx="96" cy="96" r="72" fill="#101119" opacity=".94"/>
    <circle v-for="i in 9" :key="i" cx="96" cy="96" :r="21 + i * 5" fill="none" stroke="#fff" :opacity=".08 + (i % 3) * .05"/>
    <circle cx="96" cy="96" r="21" :fill="'hsl(' + hue + ', 93%, 73%)'"/>
    <g fill="none" stroke="white" stroke-width="4" stroke-linecap="round">
      <path d="M18 20v9m8-15v22m8-17v12m8-10v6"/>
    </g>
  </svg>
</template>
