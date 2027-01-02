<script setup lang="ts">
import { useProfilePreview } from './profile-preview'
import { clipLength, startOf } from '../shared/anthem'
import { Square } from '@lucide/vue'
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { ArrowLeft, ChevronRight, UsersRound, Radio, Search, UserRoundPlus, CircleUserRound, ListMusic, LockKeyhole, Play,
  Ellipsis, Check, X, Flag, ShieldBan, Pencil, Settings2, ShieldCheck, Cloud, RefreshCw, Headphones, UserCheck, RadioTower, Shield, AudioLines, LogOut } from '@lucide/vue'
import type { SocialController } from './controller'
import { liveProfile, type VisibleProfile, type Publication, type MediaKind } from '../shared/policy'
import { patchPresence } from './live'
import { randomId } from '../shared/vault'
import { errorMessage, parseInvite } from './host'
import { parseReference, type SocialTarget } from '../shared/links'
import ShareLink from './ShareLink.vue'
import CatalogCover from './CatalogCover.vue'
import { fallbackTheme, sampleBanner, type ProfilePalette } from './profile-theme'
import Portrait from './Portrait.vue'
import AuthPanel from './AuthPanel.vue'
import SettingsPanel from './SettingsPanel.vue'
import SignOutDialog from './SignOutDialog.vue'
import NearPanel from './NearPanel.vue'
import ModerationPanel from './ModerationPanel.vue'
import SocialDialog from './SocialDialog.vue'
import CollectionPanel from './CollectionPanel.vue'
import './social.css'
import './profile.css'
import './friends-drawer.css'
const props = defineProps<{ client: SocialController, source?: string, target?: SocialTarget, shortcut?: 'mine'|'edit'|'privacy'|'account' }>()
const c = props.client, s = c.state
type View = 'friends'|'search'|'mine'|'profile'|'collection'|'playlist'|'edit'|'privacy'|'account'|'backup'|'near'|'auth'|'moderation'
type Group = 'friends'|'incoming'|'followers'|'following'
const view = ref<View>('friends')
// A drawer changes the foreground controls, not the page that owns the scroll and the profile theme.
const isDrawer = (name: View) => ['friends', 'search', 'near', 'auth'].includes(name)
const underneath = ref<View>()
const page = computed(() => underneath.value ?? view.value)
const controls = ref<HTMLElement>()
let returnFocus: HTMLElement | null = null
function closeDrawer() {
  if (!underneath.value) return false
  serial++
  view.value = underneath.value
  underneath.value = undefined
  people.value = []
  s.error = s.notice = ''
  const trigger = returnFocus
  returnFocus = null
  void nextTick(() => {
    const button = trigger?.isConnected ? trigger : controls.value?.querySelector<HTMLElement>('.of-title, .of-actions button')
    button?.focus({ preventScroll: true })
  })
  return true
}
const groups: Record<Group, string> = { friends: 'Amigos', incoming: 'Solicitudes', followers: 'Seguidores', following: 'Siguiendo' }
const group = ref<Group>('friends')
const query = ref(''), people = ref<VisibleProfile[]>([]), searched = ref(false)
const detail = ref<VisibleProfile>()
const profile = computed(() => {
  const row = page.value === 'mine' ? s.me : detail.value
  return row && liveProfile(row, s.now)
})
const profileOpen = computed(() => (page.value === 'mine' || page.value === 'profile') && !!profile.value)
const poster = ref<ReturnType<typeof sampleBanner>>()
watch(() => profileOpen.value && [profile.value?.id, profile.value?.banner?.id].join(':'), () => { poster.value = undefined })
const emit = defineEmits<{ close: [], drawer: [active: boolean], palette: [value: ProfilePalette | undefined], heading: [value: { name: string, canPlay: boolean, scrolled: boolean } | undefined] }>()
const embeddedBar = c.host.platform === 'Windows' || c.host.platform === 'Web'
const title = ref<HTMLElement>()
const compact = ref(false)
function measureHeading() {
  compact.value = !!title.value && title.value.getBoundingClientRect().bottom < (embeddedBar ? 80 : 60)
}
watch(title, (el, _, cleanup) => {
  compact.value = false
  if (!el) return
  const observer = new IntersectionObserver(measureHeading, { rootMargin: (embeddedBar ? '-80px' : '-60px') + ' 0px 0px' })
  observer.observe(el)
  measureHeading()
  cleanup(() => observer.disconnect())
}, { flush: 'post' })
watch([profileOpen, () => profile.value?.name, () => !!profile.value?.anthem, compact, () => s.lost, () => s.busy], () => {
  const p = profile.value
  emit('heading', profileOpen.value && p ? { name: p.name, scrolled: compact.value,
    canPlay: !!p.anthem && p.rel.approved && !s.busy && !s.lost } : undefined)
})
function back() { if (!closeDrawer() && profileOpen.value) go(previous.value === 'search' ? 'search' : 'friends', true, false) }
function playProfile() {
  if (profileOpen.value && profile.value && !s.lost && !s.busy) playAnthem(profile.value)
}
defineExpose({ back, playProfile, friends: () => { if (!closeDrawer()) go('friends') } })
const bannerColor = computed(() => profile.value?.mood?.color || '#30343b')
const palette = computed(() => profileOpen.value
  ? poster.value ?? fallbackTheme(bannerColor.value) : undefined)
// Teleport leaves the profile DOM. Carry its colours explicitly into the floating drawer.
const drawerPalette = computed(() => {
  const p = palette.value
  return p && { ...p, '--of-surface': p['--of-top'], '--of-drawer-end': p['--of-bg'], '--of-accent': p['--text'], '--of-ink': p['--of-bg'] }
})
watch(palette, value => emit('palette', value), { immediate: true })
const preview = useProfilePreview(c)
watch(() => [profileOpen.value, profile.value?.id, profile.value?.rel.approved, profile.value?.anthem?.videoId, profile.value?.anthem?.start].join(':'), preview.stop)
watch(preview.failure, message => { if (message) s.error = message })
function playAnthem(p: VisibleProfile) {
  if (preview.active.value) return preview.stop()
  const id = p.anthem?.videoId
  if (!id) return
  const key = serial
  void c.run(async () => {
    const fresh = p.rel.self ? s.me : await c.profile(p.id)
    if (key !== serial || !s.foreground || s.lost) return
    if (!p.rel.self) detail.value = fresh
    if (!fresh?.rel.approved || fresh.anthem?.videoId !== id || startOf(fresh.anthem) !== startOf(p.anthem!)) throw Error('La canción de perfil ha cambiado.')
    preview.toggle(fresh.anthem)
  })
}
const list = ref(''), source = ref('')
const collectionKey = ref(0)
const sharing = ref(false)
const drawer = computed(() => isDrawer(view.value))
const fullPage = computed(() => !isDrawer(page.value))
watch(fullPage, full => emit('drawer', !full), { immediate: true })
function dismiss() {
  if (sharing.value) { sharing.value = false; return }
  if (closeDrawer()) return
  if (c.host.close) c.host.close()
  else emit('close')
}
function escape(e: KeyboardEvent) {
  if (e.defaultPrevented || e.key !== 'Escape' || document.querySelector('dialog[open],.of-shade')) return
  if (!drawer.value) return
  e.preventDefault()
  if (view.value === 'friends') dismiss()
  else go('friends')
}
function sharePlaylist(event: MouseEvent) {
  // A tap in WebKit does not focus the trigger before showModal().
  if (event.currentTarget instanceof HTMLElement) event.currentTarget.focus({ preventScroll: true })
  s.error = s.notice = ''
  sharing.value = true
}
const menu = ref(false)
const leaving = ref(false)
const report = ref<{owner: string, kind: string, id?: string}>()
const reason = ref(''), block = ref<VisibleProfile>()
const focused = ref<HTMLElement>()
const me = computed(() => s.me)
const previous = ref<View>('friends')
const displayed = computed(() => (view.value === 'friends' && group.value === 'friends' ? s.friends : people.value)
  .map(row => liveProfile(row, s.now)))
const locked = computed(() => s.pending || s.privateUntil > s.now)
const timeLeft = computed(() => Math.max(0, Math.ceil((s.privateUntil - s.now) / 60000)))
let serial = 0
let lastProfile = ''
function go(next: View, refresh = true, overlay = true) {
  serial++
  if (overlay && isDrawer(next) && !drawer.value) {
    underneath.value = view.value
    returnFocus = document.activeElement as HTMLElement | null
  } else if (!isDrawer(next)) {
    if (next === underneath.value && next === 'mine') { closeDrawer(); return }
    if (view.value !== next) previous.value = view.value
    underneath.value = undefined
    returnFocus = null
  }
  view.value = next
  sharing.value = menu.value = leaving.value = false
  block.value = report.value = undefined
  s.error = s.notice = ''
  if (drawer.value) void nextTick(() => {
    const panel = underneath.value ? controls.value : focused.value
    panel?.scrollTo(0, 0)
    panel?.querySelector<HTMLElement>(next === 'search' ? 'input[type=search]' : '.of-dismiss')?.focus({ preventScroll: true })
  })
  else {
    focused.value?.closest('main')?.scrollTo(0, 0)
    document.scrollingElement?.scrollTo(0, 0)
  }
  if (next === 'collection') { list.value = ''; source.value = ''; collectionKey.value++ }
  if (next === 'search') { people.value = []; searched.value = false; if (!overlay && query.value) void c.run(searchPeople) }
  if (next === 'friends') { group.value = 'friends'; people.value = []; if (me.value) void c.showFriends().catch(e => { s.error = errorMessage(e) }) }
  if (next === 'mine' && refresh) void c.showSelf().catch(e => { s.error = errorMessage(e) })
}
async function openProfile(id: string) {
  if (id === me.value?.id) { go('mine'); return }
  const version = ++serial
  try {
    const p = await c.profile(id)
    if (version !== serial) return
    if (s.lost) return
    lastProfile = p.id
    detail.value = p
    go('profile')
  } catch (e) { detail.value = undefined; s.error = errorMessage(e) }
}
function openList(id: string) { collectionKey.value++; list.value = id; source.value = ''; go('playlist') }
async function openTarget(target: SocialTarget) {
  if (!s.config) {
    try { await c.connect() }
    catch (err) { s.error = errorMessage(err); return }
  }
  if (target.kind === 'profile') await openProfile(target.id)
  else openList(target.id)
}
async function searchPeople() {
  const q = query.value.trim()
  const ref = parseReference(q, c.transport.origin)
  if (ref) return openTarget(ref)
  if (/^(https?:|openfy[-:])/i.test(q) && !parseInvite(q)) throw new Error('El enlace de Openfy no es válido.')
  if (parseInvite(q) && me.value) {
    const p = await c.request<VisibleProfile>('invite/redeem', { id: parseInvite(q) })
    await openProfile(p.id)
    return
  }
  if (!q) return
  const before = ++serial
  const rows = await c.request<VisibleProfile[]>('people', { query: q })
  if (before === serial && !s.lost) { people.value = rows; searched.value = true }
}
async function loadGroup(k: Group) {
  const version = ++serial
  group.value = k
  people.value = []
  if (k === 'friends') { await c.showFriends(); return }
  const rows = await c.group(k)
  if (version === serial && !s.lost) people.value = rows
}
function change(p: VisibleProfile, action: string) {
  void c.run(async () => {
    const { person } = await c.mutate('relationship', { change: action, id: p.id, version: me.value?.version }, randomId())
    await c.showFriends()
    if (action === 'block') { underneath.value = undefined; view.value = 'friends'; detail.value = undefined; go('friends'); s.notice = 'Cuenta bloqueada. Se retiraron las relaciones en ambos sentidos.' }
    else if (view.value === 'profile') {
      if (person) { lastProfile = person.id; detail.value = person }
      else await openProfile(p.id)
    } else if (view.value === 'friends' || view.value === 'search') {
      const kept = view.value === 'search' || group.value !== 'friends' && !!me.value?.[group.value].includes(p.id)
      if (kept && !person) await (view.value === 'search' ? searchPeople() : loadGroup(group.value))
      else people.value = people.value.filter(row => kept || row.id !== p.id).map(row => row.id === p.id ? person! : row)
    }
  })
}
function followAction(p: VisibleProfile) {
  if (!me.value) { go('auth'); return }
  change(p, p.rel.follower || p.rel.requested ? 'unfollow' : 'follow')
}
function followLabel(p: VisibleProfile) {
  return p.rel.requested ? 'Cancelar solicitud' : p.rel.follower ? 'Dejar de seguir' : p.visibility === 'private' ? 'Solicitar seguimiento' : 'Seguir'
}
function openReport(p: VisibleProfile, kind: 'profile'|MediaKind = 'profile') {
  report.value = { owner: p.id, kind, id: kind === 'profile' ? undefined : p[kind]?.id }
  reason.value = ''
  menu.value = false
}
function playlistReport(p: Publication) {
  report.value = { owner: p.owner, id: p.id, kind: 'playlist' }
  reason.value = ''
}
function sendReport() {
  void c.run(async () => {
    await c.request('report', { ...report.value, reason: reason.value })
    report.value = undefined
    s.notice = 'Denuncia enviada a revisión.'
  })
}
function listen(p: VisibleProfile, last = false) {
  void c.run(async () => {
    const fresh = await c.profile(p.id)
    const song = last ? fresh.last?.song : fresh.now
    if (!song) throw new Error('Esta escucha ya no está disponible.')
    c.host.play([song], 0)
  })
}
function status(p: VisibleProfile) {
  if (p.now) return p.now.title + (p.now.artists.length ? ' · ' + p.now.artists.join(', ') : '')
  if (p.last) return 'Última escucha · ' + p.last.song.title
  return p.online ? 'En línea' : '@' + p.handle
}
function loginDone() {
  if (s.locked) go('backup')
  else if (props.target) void openTarget(props.target)
  else if (props.source) { go('collection'); source.value = props.source }
  else go('mine', false)
}
function privateAction() {
  void c.run(() => c.privateSession(s.pending ? true : !locked.value))
}
async function reload() {
  if (!s.foreground) return
  if (page.value === 'profile' && lastProfile) {
    const key = serial
    try {
      const p = await c.profile(lastProfile)
      if (key === serial && !s.lost) detail.value = p
    } catch { if (key === serial) { detail.value = undefined; underneath.value = undefined; view.value = 'friends'; go('friends'); s.error = 'Este perfil ya no está disponible.' } }
  }
  if (view.value === 'friends' && me.value && group.value !== 'friends') await loadGroup(group.value).catch(() => { people.value = [] })
  else if (view.value === 'search' && searched.value && query.value) await searchPeople().catch(() => { people.value = [] })
}
watch(() => s.generation, () => { underneath.value = undefined; view.value = 'friends'; returnFocus = null; detail.value = undefined; people.value = []; query.value = ''; go('friends') })
watch([view, detail, people, group], () => {
  s.showFriends = view.value === 'friends' && group.value === 'friends'
  const visible = view.value === 'search' || view.value === 'friends' && group.value !== 'friends' ? people.value : []
  s.watched = page.value === 'profile' && detail.value ? [detail.value, ...visible] : visible
  s.opened = page.value === 'profile' && detail.value ? detail.value.id : ''
})
function hideProtected() {
  serial++
  detail.value = undefined
  people.value = []
  menu.value = false
  report.value = block.value = undefined
}
watch(() => s.foreground, on => { if (on) void reload(); else hideProtected() })
watch(() => s.lost, lost => { if (lost) hideProtected() })
watch(() => s.resumed, () => void reload())
watch(() => s.frame, frame => {
  if (!frame || !s.foreground) return
  if (s.watched.some(p => frame.reset?.includes(p.id)) || frame.self && view.value === 'friends' && group.value !== 'friends') {
    hideProtected()
    void reload()
  } else if (page.value === 'profile' && detail.value && frame.stale?.includes(detail.value.id)) {
    // Only the published lists changed. The person is still authorized.
    void reload()
  } else if (frame.patches) {
    if (detail.value) detail.value = patchPresence(detail.value, frame)
    people.value = people.value.map(p => patchPresence(p, frame))
  }
})
onMounted(async () => {
  document.addEventListener('keydown', escape)
  s.active = true
  s.showFriends = !props.shortcut
  if (me.value && props.shortcut) go(props.shortcut, false)
  await c.init()
  if (!s.active) return
  if (me.value) {
    if (props.shortcut && view.value === 'friends') go(props.shortcut, false)
    await c.resume()
    if (props.source) { go('collection'); source.value = props.source }
  }
  if (props.target) await openTarget(props.target)
})
onBeforeUnmount(() => { document.removeEventListener('keydown', escape); emit('heading', undefined); emit('palette', undefined); s.active = false; serial++; s.watched = []; s.opened = '' })
</script>

<template>
  <div ref="focused" class="of-social" :role="!fullPage ? 'complementary' : undefined" :aria-label="!fullPage ? 'Amigos' : undefined" :class="{ 'of-drawer': !fullPage, 'of-native': c.host.platform !== 'Web', 'of-windows': c.host.platform === 'Windows',
    'of-profile': profileOpen, 'of-integrated': profileOpen && embeddedBar, 'of-compact': compact, 'of-bright': palette?.colorScheme === 'light', 'of-publication': page === 'playlist' }" :style="palette">
    <Teleport to="body" :disabled="!underneath">
    <div ref="controls" :class="underneath ? ['of-social', 'of-drawer', { 'of-native': c.host.platform !== 'Web' }] : undefined"
      :style="underneath ? drawerPalette : { display: 'contents' }" :role="underneath ? 'complementary' : undefined" :aria-label="underneath ? 'Amigos' : undefined">
    <header class="of-head">
      <button v-if="profileOpen && !drawer && !embeddedBar" class="of-icon" aria-label="Volver" @click="back"><ArrowLeft :size="21"/></button>
      <button v-else-if="drawer && view === 'search'" class="of-icon" aria-label="Volver a Amigos" @click="go('friends')"><ArrowLeft :size="19"/></button>
      <button v-else-if="!profileOpen && !drawer" class="of-icon" aria-label="Cerrar Amigos" @click="dismiss"><X :size="19"/></button>
      <button v-if="drawer || !profileOpen" class="of-title" :disabled="s.busy && view === 'auth'" @click="go('friends')">Amigos</button>
      <template v-else-if="compact && !embeddedBar && profile">
        <button v-if="profile.anthem" class="of-icon" aria-label="Reproducir canción" :disabled="s.busy || s.lost" @click="playProfile"><Square v-if="preview.active.value" :size="14" fill="currentColor"/><Play v-else :size="16" fill="currentColor"/></button>
        <strong class="of-mini-name">{{ profile.name }}</strong>
      </template>
      <div v-if="view !== 'auth' || !s.busy" class="of-actions">
        <button v-if="profileOpen && !drawer && embeddedBar" class="of-icon" aria-label="Amigos" title="Amigos" @click="go('friends')"><UsersRound :size="20"/></button>
        <button class="of-icon" :aria-pressed="view === 'search'" aria-label="Buscar personas" title="Buscar personas" @click="go('search')"><Search :size="21"/></button>
        <button v-if="me || s.returning" class="of-icon" :aria-pressed="view === 'near'" aria-label="Conectar cerca" title="Conectar cerca" @click="go('near')"><Radio :size="22"/></button>
        <button v-if="me" class="of-account" aria-label="Mi perfil" @click="go('mine')"><Portrait :client="c" :owner="me.id" :name="me.name" :media="me.avatar" :mood="me.mood"/></button>
        <button v-else-if="!s.returning && view !== 'auth'" class="of-chip" @click="go('auth')">Entrar</button>
      </div>
      <button v-if="drawer" class="of-icon of-dismiss" aria-label="Cerrar Amigos" title="Cerrar Amigos" @click="dismiss"><X :size="19"/></button>
    </header>
    <div v-if="s.lost" role="status" class="of-message">Reconectando con Amigos… El contenido compartido volverá cuando se confirme el acceso.</div>
    <div v-if="s.activityPaused" role="status" class="of-message">Se alcanzó el límite diario de actividad. Tus escuchas siguen en este equipo. La publicación se reanudará mañana a las 00:00 UTC.</div>
    <div v-if="s.error && !sharing" role="alert" class="of-message of-error">{{ s.error }}<button class="of-icon" aria-label="Cerrar aviso" @click="s.error = ''"><X :size="16"/></button></div>
    <div v-if="s.notice && !sharing" role="status" class="of-message">{{ s.notice }}<button class="of-icon" aria-label="Cerrar aviso" @click="s.notice = ''"><X :size="16"/></button></div>
    <div v-if="s.busy" class="of-progress" role="status" aria-label="Actualizando"/>
    <div v-if="!s.ready" class="of-loading">Abriendo Amigos…</div>
    <div v-else-if="view === 'auth'">
      <AuthPanel :client="c" @done="loginDone" @back="go('friends')"/>
    </div>
    <template v-else-if="view === 'friends' || view === 'search'">
      <div v-if="!me && s.returning && view === 'friends'" class="of-form">
        <h2>Tu cuenta sigue en el dispositivo</h2>
        <p>Reconecta para ver los perfiles. También puedes guardar una invitación para después.</p>
        <button v-if="s.cachedLibrary" class="of-chip" @click="go('collection')"><ListMusic :size="19"/> Abrir biblioteca sin conexión</button>
        <button class="of-chip" :disabled="s.pending" @click="privateAction"><LockKeyhole :size="16"/> {{ s.pending ? 'Sesión privada pendiente de conexión' : 'Activar sesión privada' }}</button>
        <button class="of-primary" @click="c.run(() => c.pulse(true))">Reintentar</button>
        <button class="of-chip" @click="go('near')"><Radio :size="20"/> Conectar cerca</button>
        <button class="of-outline of-signout" :disabled="s.busy" @click="leaving = true"><LogOut :size="18"/> Cerrar sesión</button>
        <SignOutDialog v-if="leaving" :client="c" @close="leaving = false"/>
      </div>
      <div v-if="!me && !s.returning && view === 'friends'" class="of-welcome">
        <svg class="of-cover" viewBox="0 0 780 305" preserveAspectRatio="xMidYMid slice" aria-hidden="true">
          <defs>
            <linearGradient id="of-vinyl" x1="0%" y1="20%" x2="85%" y2="100%"><stop stop-color="#79f9d1"/><stop offset="1" stop-color="#266e79"/></linearGradient>
            <linearGradient id="of-iris" x1="0%" y1="0%" x2="100%" y2="70%"><stop stop-color="#ffd8a1"/><stop offset=".68" stop-color="#fb9171"/><stop offset="1" stop-color="#9c4354"/></linearGradient>
          </defs>
          <g transform="translate(570 111) rotate(-21)">
            <circle r="162" fill="#0d4843"/><circle v-for="i in 26" :key="i" :r="39 + i * 4.5" stroke="url(#of-vinyl)" fill="none" :stroke-opacity=".23 + (i % 4) * .095"/>
            <circle r="48" fill="url(#of-vinyl)"/><circle r="11" fill="#123d3b"/><circle cy="-122" r="10" fill="#b3ffe7"/>
          </g>
          <g transform="translate(725 241)">
            <circle r="130" fill="url(#of-iris)"/><circle v-for="i in 18" :key="i" :r="35 + i * 5" stroke="#844232" fill="none" stroke-opacity=".3"/>
            <circle r="36" fill="#350f23"/><circle r="8" fill="#ffb49a"/>
          </g>
        </svg>
        <div class="of-welcome-text">
          <h2>La música<br>de tu gente</h2>
          <p>Encuentra a tus amigos, escucha sus recomendaciones y comparte tus playlists a tu manera.</p>
          <div class="of-actions">
            <button class="of-white" @click="go('auth')">Iniciar sesión <ChevronRight :size="16"/></button>
            <button class="of-link" @click="go('search')">Explorar perfiles</button>
          </div>
        </div>
      </div>
      <template v-if="view === 'friends' && !me && !s.returning">
        <div class="of-benefits">
          <div><RadioTower/><h3>Escucha con amigos</h3><p>Síganse mutuamente para ver la música que comparten.</p></div>
          <div><Shield/><h3>Tú eliges quién ve qué</h3><p>Tu actividad comienza oculta. Comparte cada playlist por separado.</p></div>
          <div><Cloud/><h3>Tu colección viaja contigo</h3><p>Recupera tu catálogo en otro equipo. Los archivos y las descargas se quedan aquí.</p></div>
        </div>
      </template>
      <template v-if="view === 'search'">
        <form class="of-search" @submit.prevent="c.run(searchPeople)">
          <Search :size="19"/><input v-model="query" type="search" aria-label="Buscar por nombre, @usuario o referencia" placeholder="Nombre, @usuario o referencia" required @input="searched = false; people = []">
          <button class="of-primary" :disabled="s.busy">Buscar</button>
        </form>
        <p v-if="!searched" class="of-hint">También puedes pegar la referencia de un perfil o una playlist.</p>
      </template>
      <template v-if="me && view === 'friends'">
        <div class="of-feed-head">
          <div><h2>Lo que escuchan</h2><p class="of-hint">Últimas 24 horas</p></div>
          <button class="of-chip" :aria-pressed="locked" @click="privateAction"><LockKeyhole :size="16"/> {{ s.pending ? 'Aplicar en todos' : locked ? 'Privada · ' + timeLeft + ' min' : 'Sesión privada' }}</button>
        </div>
        <p v-if="locked" class="of-note"><template v-if="s.pending">Oculta en este equipo. Pendiente de conexión para aplicarla a toda la cuenta.</template><template v-else>Tu actividad está oculta en todos los equipos<span class="of-wide"> y en Discord</span>. El historial personal sigue activo.</template></p>
        <button v-if="s.locked || s.sync" class="of-line" @click="go('backup')"><span>{{ s.locked ? 'Desbloquear biblioteca privada' : 'Revisar sincronización pendiente' }}</span><ChevronRight :size="17"/></button>
        <div class="of-tabs">
          <button v-for="(label, k) in groups" :key="k" :aria-pressed="group === k" @click="c.run(() => loadGroup(k))">{{ label }}<b v-if="k === 'incoming' && me.incoming.length">{{ me.incoming.length }}</b></button>
        </div>
      </template>
      <template v-if="me || view === 'search'">
        <div v-if="!displayed.length && (view !== 'search' || searched)" class="of-empty">
          <UsersRound :size="36" :stroke-width="1.55"/>
          <h3>{{ view === 'search' ? 'Sin coincidencias' : group === 'friends' ? 'Encuentra a tu gente' : group === 'incoming' ? 'No tienes solicitudes pendientes' : 'Todavía no hay personas aquí' }}</h3>
          <p>{{ view === 'search' ? 'Prueba con el @usuario exacto.' : group === 'friends' ? 'Cuando dos personas se siguen, aparecen aquí como amigas.' : '' }}</p>
          <div v-if="view === 'friends' && group === 'friends'" class="of-actions">
            <button class="of-primary" @click="go('search')"><UserRoundPlus :size="17"/> Buscar personas</button>
            <button class="of-chip" @click="go('near')"><Radio :size="18"/> Conectar cerca</button>
          </div>
        </div>
        <div v-for="p in displayed" :key="p.id" class="of-row">
          <button class="of-person" @click="openProfile(p.id)">
            <div class="of-presence"><Portrait :client="c" :owner="p.id" :name="p.name" :mood="p.mood" :media="p.avatar"/><i v-if="p.online" title="En línea"/></div>
            <span class="of-grow"><strong>{{ p.name }} <LockKeyhole v-if="p.visibility === 'private'" :size="13"/></strong><small>{{ status(p) }}</small></span>
          </button>
          <template v-if="view === 'friends' && group === 'incoming'">
            <button class="of-chip" @click="change(p, 'accept')">Aceptar</button>
            <button class="of-icon" aria-label="Descartar" @click="change(p, 'reject')"><X :size="18"/></button>
          </template>
          <button v-else-if="p.now || p.last" class="of-icon" aria-label="Escuchar canción" @click="listen(p, !p.now)"><Play :size="17" fill="currentColor"/></button>
          <button v-else-if="view === 'search' && !p.rel.follower" class="of-chip" @click="followAction(p)">{{ followLabel(p) }}</button>
          <button v-else class="of-icon" aria-label="Ver perfil" @click="openProfile(p.id)"><ChevronRight :size="19"/></button>
        </div>
      </template>
    </template>
    <NearPanel v-else-if="view === 'near' && (me || s.returning)" :client="c" @open="openProfile" @back="go('friends')"/>
    </div>
    </Teleport>
    <template v-if="profileOpen && profile">
      <div class="of-hero">
        <Portrait :client="c" :owner="profile.id" :name="profile.name" :key="profile.banner?.id || profile.id" :media="profile.banner" :mood="profile.mood" banner @poster="poster = sampleBanner($event)"/>
        <div class="of-id">
          <Portrait :client="c" :owner="profile.id" :name="profile.name" :media="profile.avatar" :mood="profile.mood"/>
          <div class="of-grow"><h2 ref="title">{{ profile.name }}</h2><p>@{{ profile.handle }} <LockKeyhole v-if="profile.visibility === 'private'" :size="14"/></p></div>
          <div class="of-actions">
            <button v-if="profile.rel.self" class="of-chip" @click="go('edit')"><Pencil :size="16"/> Editar perfil</button>
            <button v-else :class="profile.rel.follower || profile.rel.requested ? 'of-chip' : 'of-primary'" @click="followAction(profile)">{{ followLabel(profile) }}</button>
            <button v-if="page === 'profile'" class="of-icon" aria-label="Actualizar perfil" @click="reload"><RefreshCw :size="17"/></button>
            <ShareLink :client="c" kind="profile" :item="profile" />
            <button v-if="!profile.rel.self" class="of-icon" aria-label="Opciones de perfil" @click="menu = !menu"><Ellipsis :size="20"/></button>
          </div>
        </div>
      </div>
      <div v-if="menu" class="of-actions of-options">
        <button v-if="profile.rel.follows" class="of-chip" @click="change(profile, 'remove')">Retirar seguidor</button>
        <button class="of-chip" @click="openReport(profile)"><Flag :size="15"/> Denunciar perfil</button>
        <button v-if="profile.avatar" class="of-chip" @click="openReport(profile,'avatar')">Denunciar foto</button>
        <button v-if="profile.banner" class="of-chip" @click="openReport(profile,'banner')">Denunciar banner</button>
        <button v-if="me" class="of-chip of-danger" @click="block = profile"><ShieldBan :size="16"/> Bloquear</button>
      </div>
      <p v-if="profile.bio" class="of-bio">{{ profile.bio }}</p>
      <button v-if="profile.anthem && profile.rel.approved" class="of-anthem" :disabled="s.busy || s.lost"
        :aria-label="(preview.active.value ? 'Detener fragmento: ' : 'Reproducir canción de perfil: ') + profile.anthem.title" @click="playAnthem(profile)">
        <CatalogCover :id="profile.anthem.videoId" :video="profile.anthem.videoId" :artwork="profile.anthem.artwork"/>
        <span class="of-grow"><strong>{{ profile.anthem.title }}</strong><small>{{ profile.anthem.artists.join(', ') }} · {{ clipLength(profile.anthem) }} s</small></span>
        <span class="of-listen"><Square v-if="preview.active.value" :size="14" fill="currentColor"/><Play v-else :size="16" fill="currentColor"/></span>
      </button>
      <div class="of-metrics">
        <span><b>{{ profile.followerCount }}</b> {{ profile.followerCount === 1 ? 'seguidor' : 'seguidores' }}</span><span><b>{{ profile.followingCount }}</b> siguiendo</span>
        <span v-if="profile.rel.friend" class="of-friend"><UserCheck :size="16"/> Amigos</span><span v-if="profile.online" class="of-friend">En línea</span>
      </div>
      <div v-if="profile.rel.self" class="of-actions of-options">
        <button class="of-chip" @click="go('privacy')"><ShieldCheck :size="16"/> Privacidad</button>
        <button class="of-chip" @click="go('backup')"><Cloud :size="16"/> Biblioteca privada</button>
        <button class="of-chip" @click="go('account')"><Settings2 :size="16"/> Cuenta</button>
        <button v-if="me?.moderator" class="of-chip" @click="go('moderation')"><Flag :size="16"/> Revisar denuncias</button>
        <button class="of-outline of-signout" :disabled="s.busy" @click="leaving = true"><LogOut :size="16"/> Cerrar sesión</button>
        <SignOutDialog v-if="leaving" :client="c" @close="leaving = false"/>
      </div>
      <div v-if="!profile.rel.approved" class="of-empty"><LockKeyhole/><h3>Esta cuenta es privada</h3><p>Solicita seguirla para ver la música que comparte con sus seguidores.</p></div>
      <template v-else>
        <button v-if="profile.now" class="of-row" @click="listen(profile)"><AudioLines :size="22"/><span class="of-grow"><small>Escuchando ahora</small><strong>{{ status(profile) }}</strong></span><Play :size="17"/></button>
        <button v-if="profile.last && profile.last.song.videoId !== profile.now?.videoId" class="of-row" @click="listen(profile, true)"><Headphones :size="22"/><span class="of-grow"><small>Última canción escuchada</small><strong>{{ profile.last.song.title }} · {{ profile.last.song.artists.join(', ') }}</strong></span><Play :size="17"/></button>
        <div class="of-line"><h3>Playlists compartidas</h3><button v-if="profile.rel.self" class="of-link" @click="sharePlaylist">Compartir playlist</button></div>
        <p v-if="!profile.lists?.length" class="of-hint">Todavía no hay playlists para mostrar.</p>
        <div v-for="p in profile.lists" :key="p.id" class="of-list-entry of-profile-list">
          <button class="of-row" @click="openList(p.id)"><CatalogCover :id="p.id" :video="p.firstVideo"/><span class="of-grow"><strong>{{ p.name }}</strong><small>{{ p.count }} {{ p.count === 1 ? 'canción' : 'canciones' }}</small></span><ChevronRight :size="18"/></button>
          <ShareLink :client="c" :item="p" kind="playlist" quick compact/>
        </div>
      </template>
    </template>
    <SettingsPanel v-else-if="me && (page === 'edit' || page === 'privacy' || page === 'account' || page === 'backup')"
      :key="page" :client="c" :start="page" @back="go('mine')" @signout="go('friends')" @saved="go('mine', false)"/>
    <CollectionPanel v-else-if="page === 'playlist' || page === 'collection'" :key="list + page + collectionKey" :client="c" :list="list" :source="source"
      @back="go(previous === 'profile' && detail ? 'profile' : me ? 'mine' : 'friends')" @open="openList" @report="playlistReport" @auth="go('auth')"/>
    <ModerationPanel v-else-if="page === 'moderation' && me?.moderator" :client="c" @back="go('mine')"/>
    <SocialDialog v-if="sharing && me && profileOpen" title="Compartir playlist" size="collection" @close="sharing = false">
      <div class="of-collection-scroll">
        <div v-if="s.error" role="alert" class="of-message of-error">{{ s.error }}</div>
        <div v-if="s.notice" role="status" class="of-message">{{ s.notice }}</div>
        <CollectionPanel :client="c" modal @back="sharing = false" @open="openList" @report="playlistReport" @auth="go('auth')"/>
      </div>
    </SocialDialog>
    <div v-if="report || block" class="of-shade" @click.self="report = block = undefined" @keydown.esc="report = block = undefined">
      <form v-if="report" class="of-modal of-stack" role="dialog" aria-modal="true" aria-label="Denunciar contenido" @submit.prevent="sendReport">
        <h3>Denunciar contenido</h3>
        <label>¿Qué ocurre?<textarea v-model.trim="reason" rows="4" maxlength="400" minlength="3" required placeholder="Describe el problema sin incluir tus datos personales."/></label>
        <div class="of-actions"><button class="of-primary" :disabled="s.busy">Enviar denuncia</button><button type="button" class="of-link" @click="report = undefined">Cancelar</button></div>
      </form>
      <div v-else-if="block" class="of-modal of-stack" role="dialog" aria-modal="true" aria-label="Bloquear cuenta">
        <h3>Bloquear a @{{ block.handle }}</h3>
        <p>Ambos dejarán de verse con estas cuentas. Se eliminarán los seguimientos y las solicitudes. Lo publicado para invitados seguirá visible sin sesión.</p>
        <div class="of-actions"><button class="of-primary" :disabled="s.busy" @click="change(block, 'block')">Confirmar bloqueo</button><button class="of-link" @click="block = undefined">Cancelar</button></div>
      </div>
    </div>
  </div>
</template>
