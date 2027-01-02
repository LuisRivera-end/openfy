<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, ref, watch } from 'vue'
import { Check, Link2, Share2 } from '@lucide/vue'
import type { SocialController } from './controller'
import { shareText, type SocialTarget } from '../shared/links'
import { copyText, systemShare } from './host'
import SocialDialog from './SocialDialog.vue'

const props = defineProps<{ client: SocialController, item: {id: string, name: string}, kind: SocialTarget['kind'], quick?: boolean, compact?: boolean }>()
const title = computed(() => props.kind === 'profile' ? 'Compartir perfil' : 'Compartir playlist')
const text = computed(() => shareText(props.client.transport.origin, props.kind, props.item.id))
const open = ref(false), status = ref<'idle'|'copying'|'copied'|'manual'|'system'>('idle')
const input = ref<HTMLInputElement>()
const canShare = !['Windows', 'Mac'].includes(props.client.host.platform) && typeof navigator.share === 'function'
let revision = 0, reset: ReturnType<typeof setTimeout> | undefined
function close() {
  revision++
  clearTimeout(reset)
  open.value = false
  status.value = 'idle'
}
async function manual(id: number) {
  if (id !== revision) return
  status.value = 'manual'
  open.value = true
  await nextTick()
  if (id === revision) { input.value?.focus(); input.value?.select() }
}
async function copy() {
  const id = ++revision
  clearTimeout(reset)
  status.value = 'copying'
  if (!await copyText(text.value)) return manual(id)
  if (id !== revision) return
  status.value = 'copied'
  reset = setTimeout(() => { status.value = 'idle' }, 2600)
}
async function send() {
  const id = ++revision
  clearTimeout(reset)
  status.value = 'system'
  const result = await systemShare(text.value, props.item.name)
  if (id !== revision) return
  if (result === 'shared') close()
  else if (result === 'cancelled') status.value = 'idle'
  else await manual(id)
}
watch(text, close)
onBeforeUnmount(close)
</script>
<template>
  <button type="button" :class="compact ? 'of-icon' : 'of-chip'"
    :aria-label="quick ? (compact ? 'Copiar enlace de ' + item.name : 'Copiar enlace') : title"
    :title="quick ? 'Copiar enlace' : title" :disabled="status === 'copying'"
    @click="quick ? copy() : open = true">
    <Check v-if="quick && status === 'copied'" class="of-success" :size="18"/>
    <Link2 v-else-if="quick" :size="18"/><Share2 v-else :size="17"/>
    <span v-if="!compact" aria-live="polite">{{ quick ? status === 'copied' ? 'Copiado' : 'Copiar enlace' : title }}</span>
    <span v-else-if="status === 'copied'" role="status" class="of-link-confirm">Copiado</span>
  </button>
  <SocialDialog v-if="open" :title="title" @close="close">
    <div class="of-share-content of-stack">
      <strong>{{ item.name }}</strong>
      <input ref="input" readonly :value="text" aria-label="Enlace de Openfy" dir="ltr" @click="input?.select()">
      <p v-if="status === 'manual'" class="of-hint" role="status">Selecciona el enlace y cópialo con el menú del dispositivo o con Ctrl+C.</p>
      <p v-else class="of-hint">El enlace respeta los permisos de {{ kind === 'profile' ? 'este perfil' : 'esta playlist' }}. También puedes pegarlo en la búsqueda de Amigos.</p>
      <button class="of-primary" :disabled="status === 'copying'" @click="copy">
        <Check v-if="status === 'copied'" :size="18"/><Link2 v-else :size="18"/>
        <span aria-live="polite">{{ status === 'copied' ? 'Enlace copiado' : status === 'copying' ? 'Copiando…' : 'Copiar enlace' }}</span>
      </button>
      <button v-if="canShare" class="of-chip" :disabled="status === 'system'" @click="send"><Share2 :size="17"/>Compartir con…</button>
    </div>
  </SocialDialog>
</template>
