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

<style>
/* The PWA has a second header and a floating navigation bar outside Amigos. */
@media (max-width: 580px) {
  .social-page .of-library :is(button, summary, input, select) {
    scroll-margin-block: 16px calc(92px + env(safe-area-inset-bottom, 0px));
  }
}
@media (max-width: 580px) and (max-height: 740px) {
  .social-page .of-social:has(.of-sharing) .of-head { margin-bottom: 4px; }
  .social-page .of-social .of-library.of-sharing { gap: 8px; }
  .social-page .of-sharing .of-audience legend { margin: 2px 0 8px; }
  .social-page .of-sharing .of-access-choice { min-height: 57px; padding-block: 6px; }
  .social-page .of-sharing .of-audience-summary { margin-top: 4px; }
  .social-page .of-sharing .of-extra > summary { padding-block: 8px; }
}
</style>
