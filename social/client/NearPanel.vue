<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { ArrowLeft, Copy, QrCode, ScanLine, Radio, UserRound, X, Share2 } from '@lucide/vue'
import QRCode from 'qrcode'
import type { SocialController } from './controller'
import type { VisibleProfile } from '../shared/policy'
import { formatInvite, parseInvite, errorMessage } from './host'
import { getInvite, offlineHandle, pendingFor, rememberInvite, resolveInvite, updateInvites, type SavedEncounter } from './near'
import Portrait from './Portrait.vue'
const props = defineProps<{ client: SocialController }>()
const emit = defineEmits<{ back: [], open: [id: string] }>()
const c = props.client, s = c.state
const image = ref(''), code = ref(''), text = ref('')
const listening = ref(false)
const people = ref<VisibleProfile[]>([])
const pending = ref<SavedEncounter[]>([])
const unknown = ref<string[]>([])
const offline = ref(false)
const permission = ref('')
let current = '', own = '', serial = 0
let timer: ReturnType<typeof setTimeout> | undefined
const shown = computed(() => c.host.near && (s.me?.discover ?? s.offlineDiscovery))
async function start() {
  if (!shown.value || !s.foreground) return
  const id = ++serial
  try {
    let next: string
    const handle = await offlineHandle()
    try {
      next = (await c.request<{ id: string }>('near/start', { secret: handle.secret })).id
      offline.value = false
    } catch (e) {
      if (navigator.onLine && s.online && !(e && typeof e === 'object' && 'code' in e && e.code === 'offline')) throw e
      next = handle.id
      offline.value = true
    }
    if (serial !== id || !s.foreground) {
      if (!offline.value) void c.request('near/stop', { id: next }).catch(() => undefined)
      return
    }
    own = handle.secret
    current = next
    listening.value = true
    c.host.near?.(next)
    timer = setTimeout(() => { stop(); void start() }, 75000)
  } catch (e) { permission.value = errorMessage(e) }
}
function stop() {
  serial++
  clearTimeout(timer)
  c.host.near?.('')
  if (current && !offline.value) void c.request('near/stop', { id: current }).catch(() => undefined)
  current = ''
  own = ''
  s.near = ''
  listening.value = false
  people.value = []
  unknown.value = []
}
watch(() => s.foreground, visible => { if (visible) void start(); else stop() })
watch(() => s.near, async id => {
  if (!listening.value || !id) return
  if (!/^[0-9a-f]{32}$/.test(id)) { permission.value = id; return }
  if (id === current) return
  if (offline.value) {
    if (!unknown.value.includes(id)) unknown.value = [...unknown.value.slice(-9), id]
    return
  }
  const before = serial
  try {
    const profile = await c.request<VisibleProfile>('near/resolve', { id, self: current })
    if (before === serial && listening.value && !people.value.find(p => p.id === profile.id)) people.value.push(profile)
  } catch { /* Discard expired discoveries, blocked accounts and late messages. */ }
})
async function invite() {
  await c.run(async () => {
    code.value = formatInvite(await getInvite(c))
    image.value = await QRCode.toDataURL(code.value, { width: 440, margin: 3, errorCorrectionLevel: 'M' })
  })
}
async function remember(id: string, type: SavedEncounter['type']) {
  pending.value = await rememberInvite(c, { id, type, created: Date.now(), own: type === 'proximity' ? own : undefined })
  unknown.value = unknown.value.filter(value => value !== id)
  s.notice = 'Encuentro guardado. Comprobaremos el acceso al recuperar la conexión.'
}
async function redeem(item: SavedEncounter) {
  try {
    const p = await resolveInvite(c, item)
    await rememberInvite(c, item, true)
    emit('open', p.id)
  } catch (e) {
    if (!navigator.onLine || (e && typeof e === 'object' && 'code' in e && e.code === 'offline')) {
      pending.value = await rememberInvite(c, item)
      s.notice = 'Encuentro guardado. Se comprobará el acceso al recuperar la conexión.'
    }
    else s.error = errorMessage(e)
  }
}
function visit() {
  const id = parseInvite(text.value)
  if (!id) { s.error = 'Usa una invitación social de Openfy. Los códigos para sincronizar la biblioteca se abren en Ajustes.'; return }
  void c.run(() => redeem({ id, type: 'invitation', created: Date.now() }))
}
watch(() => s.scan, raw => { if (raw) { text.value = raw; s.scan = ''; visit() } })
async function share() {
  if (navigator.share) await navigator.share({ text: code.value })
  else { await navigator.clipboard.writeText(code.value); s.notice = 'Invitación copiada.' }
}
async function reconnect() {
  await c.pulse(true)
  await updateInvites(c).catch(() => undefined)
  if (offline.value) { stop(); void start() }
}
onMounted(async () => {
  window.addEventListener('online', reconnect)
  pending.value = await pendingFor(c)
  await start()
})
onBeforeUnmount(() => { stop(); window.removeEventListener('online', reconnect) })
</script>
<template>
  <div class="of-form">
    <button class="of-link" @click="emit('back')"><ArrowLeft :size="17"/> Amigos</button>
    <h2>Conectar cerca</h2>
    <template v-if="shown">
      <div class="of-radar" :class="{ 'of-radar-on': listening }"><Radio :size="37"/></div>
      <p>{{ permission || (offline ? 'Sin conexión. Para volver a encontrarse, ambos deben guardar el encuentro.' : 'Abre esta pantalla en ambos teléfonos. Solo serás visible mientras esté abierta.') }}</p>
      <button v-for="p in people" :key="p.id" class="of-row" @click="emit('open', p.id)">
        <Portrait :client="c" :name="p.name" :media="p.avatar" :owner="p.id"/><span class="of-grow"><strong>{{ p.name }}</strong><small>@{{ p.handle }}</small></span>
      </button>
      <button v-for="(id, i) in unknown" :key="id" class="of-line" @click="c.run(() => remember(id, 'proximity'))">Teléfono cercano {{ i + 1 }} <span>Guardar encuentro</span></button>
    </template>
    <p v-else class="of-hint">{{ c.host.near ? 'Activa la detección en Privacidad para encontrar teléfonos cercanos.' : 'Comparte una invitación o pega la que te enviaron. En teléfonos compatibles también puedes detectar a personas cercanas.' }}</p>
    <div class="of-actions">
      <button class="of-primary" :disabled="s.busy" @click="invite"><QrCode :size="18"/> {{ code ? 'Nuevo código' : 'Mostrar mi QR' }}</button>
      <button v-if="c.host.scan" class="of-chip" @click="c.host.scan()"><ScanLine :size="18"/> Escanear QR</button>
    </div>
    <div v-if="image" class="of-qr">
      <img :src="image" alt="Código de invitación social de un solo uso" width="220" height="220">
      <p>Válido para una persona durante un máximo de 24 horas.</p>
      <code class="of-code">{{ code }}</code>
      <button class="of-chip" @click="c.run(share)"><Share2 :size="17"/> Compartir invitación</button>
    </div>
    <form class="of-stack" @submit.prevent="visit">
      <label>Invitación<input v-model.trim="text" required placeholder="Pega aquí el código de Openfy"></label>
      <button class="of-outline" :disabled="s.busy">Abrir invitación</button>
    </form>
    <template v-if="pending.length">
      <h3>Encuentros pendientes</h3>
      <div v-for="p in pending" :key="p.id" class="of-line">
        <button class="of-link" @click="c.run(() => redeem(p))">Comprobar · {{ new Date(p.created).toLocaleString('es-MX') }}</button>
        <button class="of-icon" aria-label="Descartar encuentro" @click="c.run(async () => { pending = await rememberInvite(c, p, true) })"><X :size="17"/></button>
      </div>
    </template>
  </div>
</template>
