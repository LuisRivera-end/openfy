<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { ArrowLeft, QrCode, ScanLine, Radio, X, Share2 } from '@lucide/vue'
import QRCode from 'qrcode'
import InviteScanner from './InviteScanner.vue'
import type { SocialController } from './controller'
import type { VisibleProfile } from '../shared/policy'
import { formatInvite, parseInvite, errorMessage, shareOrCopy } from './host'
import { SocialError } from './transport'
import { cancelInvite, getInvite, offlineHandle, pendingFor, rememberInvite, resolveInvite, updateInvites, type SavedEncounter } from './near'
import Portrait from './Portrait.vue'
const props = defineProps<{ client: SocialController }>()
const emit = defineEmits<{ back: [], open: [id: string] }>()
const c = props.client, s = c.state
const image = ref(''), code = ref(''), text = ref('')
const scanning = ref(false)
const listening = ref(false)
const people = ref<VisibleProfile[]>([])
const pending = ref<SavedEncounter[]>([])
const unresolved = ref<SavedEncounter>()
const unknown = ref<string[]>([])
const offline = ref(false)
const permission = ref('')
let current = '', own = '', serial = 0
let mounted = false
let timer: ReturnType<typeof setTimeout> | undefined
const shown = computed(() => c.host.near && (s.me?.discover ?? s.offlineDiscovery))
async function start() {
  if (!mounted || !shown.value || !s.foreground) return
  const id = ++serial
  permission.value = ''
  try {
    let next: string
    let local = false
    const handle = await offlineHandle()
    try {
      next = (await c.request<{ id: string }>('near/start', { secret: handle.secret })).id
    } catch (e) {
      if (!(e instanceof SocialError && e.code === 'offline')) throw e
      next = handle.id
      local = true
    }
    if (serial !== id || !mounted || !s.foreground || !shown.value) {
      if (!local) void c.request('near/stop', { id: next }).catch(() => undefined)
      return
    }
    offline.value = local
    own = handle.secret
    current = next
    listening.value = true
    c.host.near?.(next)
    timer = setTimeout(() => { stop(); void start() }, 75000)
  } catch (e) { if (serial === id) permission.value = errorMessage(e) }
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
watch(() => !!shown.value && s.foreground, visible => { if (visible) void start(); else stop() })
function anonymous(id: string) {
  if (!unknown.value.includes(id) && !pending.value.some(row => row.id === id))
    unknown.value = [...unknown.value.slice(-9), id]
}
watch(() => s.near, async id => {
  if (!listening.value || !id) return
  if (!/^[0-9a-f]{32}$/.test(id)) { permission.value = id; return }
  if (id === current) return
  if (offline.value) return anonymous(id)
  const before = serial
  try {
    const profile = await c.request<VisibleProfile>('near/resolve', { id, self: current })
    if (before === serial && listening.value && !people.value.find(p => p.id === profile.id)) people.value.push(profile)
  } catch (e) {
    // A peer may be offline. Never distinguish an expired or blocked peer from an unknown ID.
    if (before === serial && listening.value && e instanceof SocialError && (e.code === 'offline' || e.status === 404)) anonymous(id)
  }
})
async function invite() {
  scanning.value = false
  await c.run(async () => {
    code.value = formatInvite(await getInvite(c))
    image.value = await QRCode.toDataURL(code.value, { width: 440, margin: 3, errorCorrectionLevel: 'M' })
  })
}
async function discard(item: SavedEncounter, outgoing = false) {
  pending.value = await cancelInvite(c, item, outgoing)
  if (outgoing) code.value = image.value = ''
  if (pending.value.some(p => p.id === item.id && p.cancelling))
    s.notice = 'Cancelación pendiente. La invitación o el encuentro pueden seguir activos hasta que el servicio lo confirme.'
  else s.notice = item.type === 'invitation' && !outgoing && !item.cancelling ? 'Invitación descartada.' : 'Cancelación confirmada.'
}
function revokeCode() {
  const id = parseInvite(code.value)
  if (id) void c.run(() => discard({ id, type: 'invitation', created: Date.now() }, true))
}
async function remember(id: string, type: SavedEncounter['type']) {
  if (type === 'proximity' && (!own || !listening.value || !unknown.value.includes(id))) return
  const row = { id, type, created: Date.now(), own: type === 'proximity' ? own : undefined }
  pending.value = await rememberInvite(c, row)
  unresolved.value = undefined
  unknown.value = unknown.value.filter(value => value !== id)
  s.notice = 'Encuentro guardado. Comprobaremos el acceso al recuperar la conexión.'
  if (type === 'proximity' && s.online) await updateInvites(c).catch(() => undefined)
}
async function redeem(item: SavedEncounter) {
  try {
    const p = await resolveInvite(c, item)
    await rememberInvite(c, item, true)
    emit('open', p.id)
  } catch (e) {
    if (e instanceof SocialError && e.status === 404 && item.type === 'invitation' && !pending.value.some(p => p.id === item.id)) {
      unresolved.value = item
    } else if (!navigator.onLine || e instanceof SocialError && e.code === 'offline') {
      pending.value = await rememberInvite(c, item)
      s.notice = 'Encuentro guardado. Se comprobará el acceso al recuperar la conexión.'
    }
    else s.error = errorMessage(e)
  }
}
function visit() {
  scanning.value = false
  unresolved.value = undefined
  const id = parseInvite(text.value)
  if (!id) { s.error = 'Usa una invitación social de Openfy. Los códigos para sincronizar la biblioteca se abren en Ajustes.'; return }
  void c.run(() => redeem({ id, type: 'invitation', created: Date.now() }))
}
function scanned(raw: string) { text.value = raw; s.scan = ''; visit() }
watch(() => s.scan, raw => { if (raw) scanned(raw) })
function scan() {
  if (c.host.scan) c.host.scan()
  else {
    image.value = ''
    scanning.value = true
  }
}
async function share() {
  const done = await shareOrCopy(code.value)
  if (done === 'copied') s.notice = 'Invitación copiada.'
  if (done === 'manual') s.notice = 'Selecciona y copia el código que aparece debajo del QR.'
}
async function refreshPending() {
  if (!mounted || !c.transport.auth) return
  const version = s.inviteRevision
  const entries = await pendingFor(c)
  if (!mounted || version !== s.inviteRevision || !c.transport.auth) return
  if (pending.value.some(row => row.cancelling) && !entries.some(row => row.cancelling) && s.notice.startsWith('Cancelación pendiente'))
    s.notice = 'No quedan cancelaciones pendientes.'
  pending.value = entries
}
// A background status request can own the reconnect even when this panel is visible.
watch(() => s.inviteRevision, () => void refreshPending().catch(e => { if (mounted) s.error = errorMessage(e) }))
async function reconnect() {
  await c.pulse(true)
  if (!mounted || !c.transport.auth) return
  await refreshPending().catch(e => { if (mounted) s.error = errorMessage(e) })
  if (offline.value) { stop(); void start() }
}
onMounted(async () => {
  mounted = true
  window.addEventListener('online', reconnect)
  try {
    pending.value = await pendingFor(c)
    if (mounted && !listening.value) await start()
  } catch (e) { if (mounted) s.error = errorMessage(e) }
})
onBeforeUnmount(() => { mounted = false; stop(); window.removeEventListener('online', reconnect) })
</script>
<template>
  <div class="of-form">
    <button class="of-link" @click="emit('back')"><ArrowLeft :size="17"/> Amigos</button>
    <h2>Conectar cerca</h2>
    <template v-if="shown">
      <div class="of-radar" :class="{ 'of-radar-on': listening }"><Radio :size="37"/></div>
      <p>{{ permission || (offline ? 'Sin conexión. Para volver a encontrarse, ambos deben guardar el encuentro.' : 'Abre esta pantalla en ambos dispositivos. Solo serás visible mientras esté abierta.') }}</p>
      <button v-for="p in people" :key="p.id" class="of-row" @click="emit('open', p.id)">
        <Portrait :client="c" :name="p.name" :media="p.avatar" :owner="p.id"/><span class="of-grow"><strong>{{ p.name }}</strong><small>@{{ p.handle }}</small></span>
      </button>
      <p v-if="unknown.length && !offline" class="of-hint">Hay dispositivos sin identificar. Si alguno está sin conexión, ambos pueden guardar el encuentro durante 24 horas.</p>
      <button v-for="(id, i) in unknown" :key="id" class="of-line" @click="c.run(() => remember(id, 'proximity'))">Dispositivo cercano {{ i + 1 }} <span>Guardar encuentro</span></button>
    </template>
    <p v-else class="of-hint">{{ c.host.near ? 'Activa la detección en Privacidad para encontrar dispositivos cercanos.' : 'Comparte una invitación o pega la que te enviaron. En dispositivos compatibles también puedes detectar a personas cercanas.' }}</p>
    <div class="of-actions">
      <button class="of-primary" :disabled="s.busy" @click="invite"><QrCode :size="18"/> {{ code ? 'Nuevo código' : 'Mostrar mi QR' }}</button>
      <button v-if="!scanning" class="of-chip" :disabled="s.busy" @click="scan"><ScanLine :size="18"/> Escanear QR</button>
    </div>
    <InviteScanner v-if="scanning" :foreground="s.foreground" @value="scanned" @close="scanning = false"/>
    <div v-if="image" class="of-qr">
      <img :src="image" alt="Código de invitación social de un solo uso" width="220" height="220">
      <p>Válido para una persona durante un máximo de 24 horas.</p>
      <code class="of-code">{{ code }}</code>
      <button class="of-chip" @click="c.run(share)"><Share2 :size="17"/> Compartir invitación</button>
      <button class="of-link" :disabled="s.busy" @click="revokeCode">Cancelar invitación</button>
    </div>
    <form class="of-stack" @submit.prevent="visit">
      <label>Invitación<input v-model.trim="text" required placeholder="Pega aquí el código de Openfy"></label>
      <button class="of-outline" :disabled="s.busy">Abrir invitación</button>
    </form>
    <div v-if="unresolved" class="of-note of-stack">
      <p>La invitación no está disponible. Si se creó sin conexión, puedes guardarla durante 24 horas para comprobarla más tarde.</p>
      <div class="of-actions">
        <button class="of-chip" @click="c.run(() => remember(unresolved!.id, 'invitation'))">Guardar invitación</button>
        <button class="of-link" @click="unresolved = undefined">Descartar</button>
      </div>
    </div>
    <template v-if="pending.length">
      <h3>Encuentros pendientes</h3>
      <div v-for="p in pending" :key="p.id" class="of-line">
        <button v-if="p.cancelling" class="of-link" @click="c.run(() => discard(p))">Reintentar cancelación · {{ new Date(p.created).toLocaleString('es-MX') }}</button>
        <template v-else>
          <button class="of-link" @click="c.run(() => redeem(p))">Comprobar · {{ new Date(p.created).toLocaleString('es-MX') }}</button>
          <button class="of-icon" aria-label="Descartar encuentro" @click="c.run(() => discard(p))"><X :size="17"/></button>
        </template>
      </div>
    </template>
  </div>
</template>
