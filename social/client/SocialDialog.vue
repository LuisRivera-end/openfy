<script setup lang="ts">
import { onBeforeUnmount, onMounted, ref } from 'vue'
import { X } from '@lucide/vue'
const props = defineProps<{ title: string, size?: 'wide'|'crop'|'song'|'collection', locked?: boolean }>()
const emit = defineEmits<{ close: [] }>()
const sheet = ref<HTMLDialogElement>()
const previous = document.activeElement as HTMLElement | null
function close() { if (!props.locked) emit('close') }
function keys(e: KeyboardEvent) {
  if (!sheet.value) return
  if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); close(); return }
  if (e.key !== 'Tab') return
  const items = sheet.value.querySelectorAll<HTMLElement>('button:enabled,input:enabled,select:enabled,textarea:enabled,[tabindex="0"]')
  const first = items[0], last = items[items.length - 1]
  if (!first || !last) { e.preventDefault(); return }
  if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus() }
  else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus() }
}
onMounted(() => {
  const el = sheet.value!
  if (typeof el.showModal === 'function') el.showModal()
  else el.setAttribute('open', '')
  el.querySelector<HTMLElement>('[data-initial],button:enabled')?.focus({ preventScroll: true })
})
onBeforeUnmount(() => {
  sheet.value?.close?.()
  if (previous?.isConnected) previous.focus({ preventScroll: true })
})
</script>
<template>
  <dialog ref="sheet" class="of-dialog" :aria-label="title" aria-modal="true" role="dialog"
    @cancel.prevent="close" @keydown="keys" @click.self="close">
    <section class="of-modal of-sheet" :class="size && 'of-sheet-' + size">
      <header class="of-dialog-head">
        <h3>{{ title }}</h3>
        <button type="button" class="of-icon" :aria-label="size === 'collection' ? 'Cerrar selector de playlists' : 'Cerrar'" :disabled="locked" @click="close"><X :size="19"/></button>
      </header>
      <slot/>
    </section>
  </dialog>
</template>
