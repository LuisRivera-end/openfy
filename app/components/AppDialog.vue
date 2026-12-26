<script lang="ts">
let lastClicked: { element: HTMLElement; time: number } | undefined
let listenerCount = 0
function recordTriggerClick(event: MouseEvent) {
  const target = (event.target as Element | null)?.closest<HTMLElement>('button, a, [tabindex]')
  if (target) lastClicked = { element: target, time: performance.now() }
}
</script>

<script setup lang="ts">
import type { SheetDragRelease } from '../composables/useGestures'
import { turnedPlayerKey } from '../composables/useMobileBigPicture'

const { t } = useI18n()
const props = defineProps<{ open: boolean; title: string; subtitle?: string }>()
const emit = defineEmits<{ close: [] }>()
const element = ref<HTMLDialogElement>()
const bodyRef = ref<HTMLElement>()
const phone = usePhone()
const appearance = useAppearanceStore()
const turned = inject(turnedPlayerKey, undefined)
const turnedScroll = useTurnedScroll(turned, event => {
  const target = event.target as Element
  if (target.closest('.queue-grip')) return
  const queue = target.closest<HTMLElement>('.queue-scroll')
  return queue && queue.scrollHeight > queue.clientHeight ? queue : element.value
})
const titleId = useId()

let closeToken = 0
let closeTimer: ReturnType<typeof setTimeout> | undefined
let endHandler: ((event: TransitionEvent) => void) | undefined
let pendingRelease: SheetDragRelease | undefined
let returnFocus: HTMLElement | null = null
let previousActive: Element | null = null
let closing = false

function captureReturnFocus(dialog: HTMLDialogElement) {
  const active = document.activeElement
  previousActive = active
  if (lastClicked && performance.now() - lastClicked.time < 500 && lastClicked.element.isConnected && !dialog.contains(lastClicked.element)) {
    returnFocus = lastClicked.element
    return
  }
  if (active instanceof HTMLElement && active !== document.body && active !== document.documentElement && !dialog.contains(active)) {
    returnFocus = active
    return
  }
  returnFocus = null
}

function restoreReturnFocus(dialog: HTMLDialogElement) {
  const target = returnFocus
  const prev = previousActive
  returnFocus = null
  previousActive = null
  if (!target?.isConnected) return
  const active = document.activeElement
  if (!active || active === document.body || active === document.documentElement || active === prev || dialog.contains(active)) {
    target.focus({ preventScroll: true })
  }
}

function cleanupCloseAnimation() {
  if (closeTimer !== undefined) {
    clearTimeout(closeTimer)
    closeTimer = undefined
  }
  const dialog = element.value
  if (dialog) {
    if (endHandler) dialog.removeEventListener('transitionend', endHandler)
    dialog.classList.remove('is-closing')
    dialog.style.transform = ''
    dialog.style.transition = ''
    dialog.style.removeProperty('--sheet-close-ms')
    dialog.style.removeProperty('--sheet-progress')
  }
  endHandler = undefined
  closing = false
}

function animateMobileClose() {
  const dialog = element.value
  if (!dialog || !dialog.open) {
    cleanupCloseAnimation()
    pendingRelease = undefined
    returnFocus = null
    previousActive = null
    return
  }
  const release = pendingRelease
  pendingRelease = undefined
  if (!phone.value || turned?.value || prefersReducedMotion() || !appearance.effectiveMotionUi) {
    cleanupCloseAnimation()
    dialog.close()
    if (!release) restoreReturnFocus(dialog)
    else returnFocus = null
    return
  }
  if (closing) return
  closing = true
  const token = ++closeToken
  const offset = release ? Math.max(0, release.offset) : Math.max(0, new DOMMatrixReadOnly(getComputedStyle(dialog).transform).m42)
  const height = dialog.offsetHeight || window.innerHeight || 1
  const remaining = Math.max(0, height - offset)
  const velocity = release?.velocity ?? 0
  const duration = velocity > 0.2 ? Math.max(120, Math.min(280, Math.round(remaining / velocity))) : 280

  const finish = () => {
    if (token !== closeToken) return
    cleanupCloseAnimation()
    if (dialog.open) dialog.close()
    if (!release) restoreReturnFocus(dialog)
    else returnFocus = null
  }

  dialog.style.setProperty('--sheet-close-ms', `${duration}ms`)
  dialog.style.transition = 'none'
  dialog.style.transform = `translateY(${offset}px)`
  void dialog.offsetHeight
  dialog.classList.add('is-closing')
  dialog.style.transition = `transform ${duration}ms cubic-bezier(.32, .72, 0, 1)`
  dialog.style.transform = 'translateY(100%)'

  endHandler = (event: TransitionEvent) => {
    if (event.target === dialog && event.propertyName === 'transform') finish()
  }
  dialog.addEventListener('transitionend', endHandler)
  closeTimer = setTimeout(finish, duration + 50)
}

function sync() {
  const dialog = element.value
  if (!dialog) return
  if (props.open) {
    closeToken++
    cleanupCloseAnimation()
    pendingRelease = undefined
    if (!dialog.open) {
      captureReturnFocus(dialog)
      dialog.showModal()
    }
  } else if (dialog.open) {
    animateMobileClose()
  }
}

function onCancel(event: Event) {
  if (event.target !== element.value) return
  if (phone.value && !turned?.value && appearance.effectiveMotionUi && !prefersReducedMotion()) {
    event.preventDefault()
    emit('close')
  }
}

function onNativeClose() {
  // The close event is asynchronous: when the dialog was reopened meanwhile, it belongs to the previous opening.
  if (element.value?.open) return
  closeToken++
  cleanupCloseAnimation()
  pendingRelease = undefined
  if (props.open) emit('close')
}

/** The dialog element is also the target for taps on its own padding; only a tap outside its box is the backdrop. */
function backdrop(event: MouseEvent) {
  if (event.target !== element.value) return
  const box = element.value.getBoundingClientRect()
  if (event.clientX < box.left || event.clientX > box.right || event.clientY < box.top || event.clientY > box.bottom) emit('close')
}

function onTouchmove(event: TouchEvent) {
  if (phone.value && !turned?.value && event.target === element.value) event.preventDefault()
}

/** On phones the dialog is a bottom sheet; dragging its grabber, header, or top-of-scroll body down dismisses it. */
const drag = useSheetDrag(element, (release) => {
  pendingRelease = release
  emit('close')
})
const bodyDrag = useSheetDrag(element, (release) => {
  pendingRelease = release
  emit('close')
}, { scrollContainer: bodyRef })

onMounted(() => {
  if (listenerCount++ === 0) window.addEventListener('click', recordTriggerClick, { capture: true, passive: true })
  sync()
})
onBeforeUnmount(() => {
  if (--listenerCount === 0) window.removeEventListener('click', recordTriggerClick, true)
  closeToken++
  cleanupCloseAnimation()
  returnFocus = null
  previousActive = null
})
watch(() => props.open, sync)
</script>

<template>
  <dialog ref="element" class="app-dialog glass" :aria-labelledby="titleId" v-bind="turnedScroll" @close="onNativeClose" @cancel="onCancel" @click="backdrop" @touchmove="onTouchmove">
    <div class="sheet-handle" v-bind="turned ? {} : drag" aria-hidden="true"><span /></div>
    <header v-bind="turned ? {} : drag"><slot name="lead" /><div class="app-dialog-heading"><h2 :id="titleId">{{ title }}</h2><p v-if="subtitle" class="app-dialog-subtitle">{{ subtitle }}</p></div><button class="icon-button" :aria-label="t('common.closeDialog')" @click="emit('close')"><OIcon name="close" /></button></header>
    <div ref="bodyRef" class="sheet-body" v-bind="turned ? {} : bodyDrag">
      <slot />
    </div>
  </dialog>
</template>
