<script setup lang="ts">
import type { DropletTabItem } from '../composables/useLiquidDroplet'

const props = defineProps<{
  items: DropletTabItem[]
  activeTab: string
  compact: boolean
}>()

const emit = defineEmits<{
  tabClick: [to: string]
  expandDock: [event: Event]
}>()

const { t } = useI18n()

const navRef = ref<HTMLElement>()
const dropletRef = ref<HTMLElement>()

const dropletVariant = useDropletVariant()
const dropletEnabled = computed(() => dropletVariant.value !== null)
const effectiveCompact = computed(() => props.compact && dropletVariant.value !== 'minimal')
const dropletActive = computed(() => dropletEnabled.value && !effectiveCompact.value)
const activeIndex = computed(() => {
  const index = props.items.findIndex(item => item.to === props.activeTab)
  return index >= 0 ? index : 0
})

const droplet = useLiquidDroplet({
  navRef,
  dropletRef,
  items: toRef(props, 'items'),
  activeIndex,
  enabled: dropletEnabled,
  compact: effectiveCompact,
  variant: dropletVariant,
  onNavigate(to) {
    void navigateTo(to)
  },
})

function onClickCapture(event: MouseEvent) {
  emit('expandDock', event)
  if (event.defaultPrevented) return
  droplet.onClickCapture(event)
}
</script>

<template>
  <nav
    ref="navRef"
    class="mobile-nav glass"
    :data-droplet-variant="dropletActive ? dropletVariant : undefined"
    :class="{
      'has-droplet': dropletActive,
      'has-motion-droplet': dropletActive,
      'has-liquid-droplet': dropletActive && dropletVariant === 'liquid',
      'is-droplet-ready': dropletActive && droplet.ready.value,
      'is-droplet-dragging': droplet.isDragging.value,
    }"
    :aria-label="t('nav.mobileLabel')"
    v-bind="droplet.handlers"
    @click.capture="onClickCapture"
  >
    <div
      ref="dropletRef"
      class="nav-droplet"
      :data-variant="dropletActive ? dropletVariant : undefined"
      :class="{
        'is-ready': dropletActive && droplet.ready.value,
        'is-dragging': droplet.isDragging.value,
      }"
      aria-hidden="true"
    >
      <span class="nav-droplet-lens" />
      <span class="nav-droplet-rim" />
      <span class="nav-droplet-specular" />
    </div>
    <NuxtLink
      v-for="(item, index) in items"
      :key="item.to"
      :to="item.to"
      :class="{
        current: activeTab === item.to,
        'is-hovered': droplet.hoveredIndex.value === index,
      }"
      @click="emit('tabClick', item.to)"
    >
      <OIcon :name="item.icon" :size="22" />
      <span>{{ item.label }}</span>
    </NuxtLink>
  </nav>
</template>
