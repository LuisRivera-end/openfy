<script setup lang="ts">
import SocialPanel from '../../social/client/SocialPanel.vue'
import { parseReference } from '../../social/shared/links'
const { ensure, social } = useSocial()
const route = useRoute()
const source = computed(() => typeof route.query.share === 'string' ? route.query.share : undefined)
const target = computed(() => {
  const hash = parseReference(route.hash.slice(1))
  if (hash) return hash
  for (const kind of ['profile','playlist'] as const) {
    const id = route.query[kind]
    if (typeof id === 'string' && /^[\da-f]{32}$/.test(id)) return { kind, id }
  }
})
onMounted(() => void ensure())
useHead({ title: 'Amigos · Openfy' })
</script>
<template>
  <div class="social-page">
    <SocialPanel v-if="social" :key="route.fullPath" :client="social" :source="source" :target="target" />
    <p v-else role="status">Abriendo Amigos…</p>
  </div>
</template>
