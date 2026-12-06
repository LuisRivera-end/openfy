<script setup lang="ts">
/**
 * Back navigation for detail pages. Goes back through Openfy's own history (so the iOS edge swipe and this button
 * agree) and falls back to the tab root on a cold start. On phones it is a sticky bar whose compact title fades in
 * once the page's own title has scrolled away (scroll-driven animation where supported).
 */
const { t } = useI18n()
const props = withDefaults(defineProps<{ title?: string; fallback: string; phoneOnly?: boolean; labels?: Record<string, string>; tint?: string; variant?: 'bar' | 'icon' }>(), { title: '', phoneOnly: false, labels: () => ({}), variant: 'bar' })
const router = useRouter()
const names = computed<Record<string, string>>(() => ({
  '/': t('nav.home'),
  '/search': t('nav.search'),
  '/library': t('library.title'),
  '/downloads': t('nav.downloads'),
  '/favorites': t('nav.favorites'),
  '/most-played': t('nav.mostPlayed'),
  '/recap': t('recap.title'),
}))
const previous = ref<string | null>(null)
const scrolled = ref(false)
const route = useRoute()
function read() { const back = window.history.state?.back; previous.value = typeof back === 'string' ? back : null }

let scrollFrame = 0
let scrollFallback = false
function updateScrolled() {
  if (scrollFrame) return
  scrollFrame = requestAnimationFrame(() => {
    scrollFrame = 0
    scrolled.value = window.scrollY > 150
  })
}
onMounted(() => {
  read()
  if (props.variant === 'bar' && typeof CSS !== 'undefined' && !CSS.supports('animation-timeline', 'scroll()')) {
    scrollFallback = true
    scrolled.value = window.scrollY > 150
    window.addEventListener('scroll', updateScrolled, { passive: true })
  }
})
onBeforeUnmount(() => {
  if (scrollFallback) window.removeEventListener('scroll', updateScrolled)
  cancelAnimationFrame(scrollFrame)
})
// The same page component can be reused for the next album or artist; history.state is current once the route is.
watch(() => route.fullPath, () => {
  if (!import.meta.client) return
  read()
  if (scrollFallback) scrolled.value = window.scrollY > 150
})
const label = computed(() => {
  const known = { ...names.value, ...props.labels }
  if (!previous.value) return known[props.fallback] || t('common.back')
  return known[previous.value.split(/[?#]/)[0]!] || t('common.back')
})
function back() {
  if (previous.value) router.back()
  else void navigateTo(props.fallback)
}
</script>

<template>
  <button v-if="variant === 'icon'" type="button" class="detail-back topbar-back" :aria-label="label && label !== t('common.back') ? t('common.backTo', { label }) : t('common.back')" @click="back"><OIcon name="back" :size="22" /></button>
  <div v-else class="detail-bar" :class="{ 'detail-bar-phone': phoneOnly, 'is-scrolled': scrolled }" :style="tint ? { background: tint } : undefined">
    <button class="detail-back" :aria-label="t('common.backTo', { label })" @click="back"><OIcon name="back" :size="24" /><span>{{ label }}</span></button>
    <span v-if="title" class="detail-bar-title" aria-hidden="true">{{ title }}</span>
  </div>
</template>
