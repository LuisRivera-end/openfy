<script setup lang="ts">
import { computed, onMounted, onBeforeUnmount, ref, watch } from 'vue'
import { ArrowLeft, Music2, Play, Copy, Flag, Eye, EyeOff, Bookmark, Check, Cloud, Share2, Pencil, Heart, ListMusic, ArrowUp, ArrowDown, X, SlidersHorizontal, ChevronDown, ChevronRight, LockKeyhole } from '@lucide/vue'
import { catalog, listSnapshot, playlistTracks, trackKey, type CatalogList } from '../shared/catalog'
import { checksum, playlistId, randomId } from '../shared/vault'
import { type Publication, type PublicationSummary, type ListPolicy } from '../shared/policy'
import type { SocialController } from './controller'
import type { YouTubeSong } from '../../shared/types/music'
import { errorMessage } from './host'
import ShareLink from './ShareLink.vue'
import CatalogCover from './CatalogCover.vue'
import { Search, Shuffle } from '@lucide/vue'
import './collection.css'
import { SocialError } from './transport'
import AudiencePicker from './AudiencePicker.vue'
import PermissionPreview from './PermissionPreview.vue'
const names = ref<Record<string, string>>({})
const props = defineProps<{ client: SocialController, list?: string, source?: string, modal?: boolean }>()
const emit = defineEmits<{ back: [], open: [id: string], report: [p: Publication], auth: [] }>()
const c = props.client, s = c.state
const selected = ref<Publication>()
const source = ref<CatalogList>()
const local = ref(false)
const linked = ref<PublicationSummary>()
const permissions = ref(false)
const showTracks = ref(false)
const publication = (id: string) => s.me?.lists?.find(row => row.source === id)
const audienceLabels = { everyone: 'Todos, incluso sin cuenta', members: 'Personas con cuenta', followers: 'Seguidores', friends: 'Amigos', selected: 'Personas elegidas', onlyMe: 'Solo yo' }
function audience(p?: PublicationSummary) {
  if (!p?.rule) return 'Privada'
  const group = p.rule.audience
  return s.me?.visibility === 'private' && ['everyone', 'members', 'followers'].includes(group)
    ? 'Seguidores aprobados' : audienceLabels[group]
}
const rule = ref<ListPolicy>({ audience: 'onlyMe', selected: [], copy: 'none', listed: true, follow: true })
const subscriptions = ref<PublicationSummary[]>([])
let indexTag: string | undefined
function clearSubscriptions() {
  indexTag = undefined
  subscriptions.value = []
}
const confirm = ref<'copy'|'remove'|'deletePrivate'>()
const tab = ref<'lists'|'favorites'|'albums'>('lists')
const unavailable = ref(false)
const lastFailure = ref('')
const canPublish = computed(() => rule.value.audience === 'onlyMe' ? !!linked.value :
  !!tracks.value.length && (rule.value.audience !== 'selected' || !!rule.value.selected.length))
const details = computed(() => [
  rule.value.listed ? 'En tu perfil' : 'Fuera del perfil',
  rule.value.follow ? 'Se puede seguir' : 'Sin seguimiento',
  rule.value.copy === 'none' ? 'Sin copias' : rule.value.copy === 'members' ? 'Copias con cuenta' : 'Copias con acceso',
].join(' · '))
const offline = computed(() => !s.me || !s.online)
const localSource = computed(() => s.local.playlists.find(p => p.id === props.source?.toLowerCase()))
const tracks = computed(() => source.value ? playlistTracks(local.value ? s.local : s.cloud, source.value) : selected.value?.songs || [])
const self = computed(() => !!s.me && selected.value?.owner === s.me.id)
const favorites = computed(() => playlistTracks(s.cloud, { id: '', name: '', trackIds: s.cloud.favorites }))
const elsewhere = computed(() => {
  const local = new Map(s.local.playlists.map(p => [p.id, listSnapshot(p)]))
  return s.cloud.playlists.filter(p => local.get(p.id) !== listSnapshot(p))
})
const name = ref('')
const privateItems = ref<string[]>([])
const editing = ref(false)
let revision = 0
function clearPublication() {
  selected.value = undefined
  if (!source.value) confirm.value = undefined
}
function showPublication(p: Publication) {
  // A confirmation applies to one revision. Reconfirm even when a newer revision still permits copying.
  if (selected.value?.version !== p.version || confirm.value === 'copy' && !p.canCopy) confirm.value = undefined
  selected.value = p
  if (lastFailure.value && s.error === lastFailure.value) s.error = ''
  lastFailure.value = ''
  unavailable.value = false
}
function failed(e: unknown) {
  clearPublication()
  clearSubscriptions()
  unavailable.value = !!props.list && e instanceof SocialError && [403, 404].includes(e.status)
  s.error = lastFailure.value = errorMessage(e)
}
async function live(copyVersion?: number) {
  if (!props.list || !s.foreground) return
  const current = ++revision
  try {
    const p = await c.readPlaylist(props.list, copyVersion)
    if (current !== revision || !s.foreground || s.lost) return
    showPublication(p)
    return p
  } catch (e) {
    if (current === revision) failed(e)
  }
}
async function refresh() {
  if (props.list) { await live(); return }
  const current = ++revision
  try {
    if (props.source && !source.value && !s.locked) {
      const p = localSource.value
      if (p) configure(p, true)
    }
    if (source.value || tab.value !== 'lists' || !s.me?.subscriptions.length || !s.foreground) {
      clearSubscriptions()
      return
    }
    const result = await c.readSubscriptions(indexTag)
    if (current === revision && s.foreground && !s.lost) {
      if (result.items) subscriptions.value = result.items
      indexTag = result.tag
      if (lastFailure.value && s.error === lastFailure.value) s.error = ''
      lastFailure.value = ''
    }
  } catch (e) {
    if (current === revision) failed(e)
  }
}
function suspend() {
  revision++
  clearPublication()
  clearSubscriptions()
}
watch([selected, subscriptions], () => {
  s.watchedLists = selected.value ? [selected.value] : subscriptions.value
})
watch(() => s.lost, lost => { if (lost && !source.value) suspend() })
watch(() => s.resumed, () => { if (!source.value && s.foreground) void refresh() })
watch(() => s.frame, frame => {
  if (!frame?.changes?.length || source.value || !s.foreground) return
  if (props.list ? frame.changes.includes(props.list) : subscriptions.value.some(row => frame.changes!.includes(row.id))) {
    suspend()
    void refresh()
  }
})
watch(() => s.foreground, foreground => {
  if (source.value) return
  if (!foreground) suspend()
  else void refresh()
})
watch([tab, () => s.me?.subscriptions.join(',')], () => {
  if (!props.list && !source.value && s.foreground) void refresh()
})
onMounted(() => { if (s.foreground) void refresh() })
onBeforeUnmount(() => { suspend(); s.watchedLists = [] })
function configure(p: CatalogList, fromLocal: boolean, known?: Publication) {
  clearSubscriptions()
  revision++
  linked.value = known || publication(p.id)
  permissions.value = !linked.value || !!known
  showTracks.value = false
  const previous = linked.value?.rule
  rule.value = previous ? { ...previous, selected: previous.selected.slice() } :
    { audience: 'onlyMe', selected: [], copy: 'none', listed: true, follow: true }
  local.value = fromLocal
  source.value = p
  name.value = p.name
  privateItems.value = p.trackIds.slice()
  editing.value = false
}
function manage(p: Publication) {
  const localList = s.local.playlists.find(t => t.id === p.source)
  const found = localList || s.cloud.playlists.find(t => t.id === p.source)
  if (!found) { s.error = 'Abre la biblioteca donde se creó esta lista para editarla.'; return }
  configure(found, !!localList, p)
}
function submit() {
  void c.run(async () => {
    const me = s.me, list = source.value
    if (!me || !list) return
    if (rule.value.audience === 'onlyMe') {
      if (linked.value) confirm.value = 'remove'
      else s.notice = 'Esta lista ya es privada.'
      return
    }
    const reuse = linked.value?.compact && linked.value.fingerprint === await checksum(listSnapshot(list))
    const p = await c.mutate<PublicationSummary>('playlist/publish', { id: linked.value?.id, version: linked.value?.version, source: list.id, name: list.name,
      rule: rule.value, songs: reuse ? tracks.value.map(t => t.videoId) : tracks.value }, randomId())
    s.notice = linked.value ? 'Permisos guardados.' : 'Playlist compartida. Ya puedes copiar el enlace.'
    linked.value = p
    permissions.value = false
    showTracks.value = false
  })
}
function withdraw(p: PublicationSummary) {
  void c.run(async () => {
    await c.mutate('playlist/withdraw', { id: p.id, version: p.version }, randomId())
    emit('back')
    s.notice = 'Se retiró la publicación. La lista original sigue en tu biblioteca.'
  })
}
function subscribe(p: Publication) {
  void c.run(async () => {
    await c.mutate('playlist/subscribe', { id: p.id, enabled: !p.following }, randomId())
    await refresh()
  })
}
function copy(p: Publication) {
  void c.run(async () => {
    const authorized = await live(p.version)
    if (!authorized) return
    const uuid = playlistId()
    const value = catalog({ songs: authorized.songs, playlists: [{ id: uuid, name: authorized.name, trackIds: authorized.songs.map(trackKey) }] })
    if (s.me && s.otherLibrary) await c.synchronize({ edit: current => catalog({
      ...current, songs: [...current.songs, ...value.songs], playlists: [...current.playlists, ...value.playlists],
    }) })
    else { await c.host.save(value); c.libraryChanged() }
    confirm.value = undefined
    s.notice = 'Copia privada guardada en tu biblioteca.'
  })
}
const filter = ref('')
const rows = computed(() => {
  const term = filter.value.trim().toLowerCase()
  return tracks.value.map((song, index) => ({ song, index })).filter(({ song }) =>
    !term || [song.title, ...song.artists, song.album].join(' ').toLowerCase().includes(term))
})
watch(() => source.value?.id || selected.value?.id, () => { filter.value = '' })
function clock(value: number | null) {
  if (!value) return '—'
  const seconds = Math.round(value)
  return Math.floor(seconds / 60) + ':' + String(seconds % 60).padStart(2, '0')
}
const total = computed(() => {
  if (tracks.value.some(t => !t.duration)) return ''
  const mins = Math.round(tracks.value.reduce((sum, t) => sum + (t.duration || 0), 0) / 60)
  return mins ? ' · ' + (mins >= 60 ? Math.floor(mins / 60) + ' h ' : '') + mins % 60 + ' min' : ''
})
function shuffle() {
  void c.run(async () => {
    const p = await live()
    if (!p?.songs.length) return
    const order = p.songs.slice()
    for (let i = order.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1))
      const item = order[i]!
      order[i] = order[j]!
      order[j] = item
    }
    c.host.play(order, 0)
  })
}
function play(items: YouTubeSong[], index = 0) {
  if (!props.list || source.value) { c.host.play(items, index); return }
  void c.run(async () => {
    const p = await live()
    if (!p) return
    const n = p.songs.findIndex(x => x.videoId === items[index]?.videoId)
    if (n < 0) throw new Error('Esta canción ya no está en la lista.')
    c.host.play(p.songs, n)
  })
}
watch(source, () => {
  if (props.modal) document.querySelector('.of-collection-scroll')?.scrollTo(0, 0)
}, { flush: 'post' })
function back() {
  if (editing.value) editing.value = false
  else if (source.value && permissions.value && linked.value?.rule) {
    const previous = linked.value.rule
    rule.value = { ...previous, selected: previous.selected.slice() }
    permissions.value = false
  } else if (source.value && !props.source) {
    source.value = undefined
    linked.value = undefined
    void refresh()
  }
  else emit('back')
  confirm.value = undefined
}
function move(i: number, amount: number) {
  const item = privateItems.value.splice(i, 1)[0]
  if (item) privateItems.value.splice(i + amount, 0, item)
}
function savePrivate(remove = false) {
  const p = source.value
  if (!p) return
  void c.run(async () => {
    await c.synchronize({ source: p, edit: catalog => ({
      ...catalog, playlists: remove ? catalog.playlists.filter(x => x.id !== p.id) :
        catalog.playlists.map(x => x.id === p.id ? { ...x, name: name.value, trackIds: privateItems.value } : x),
    }) })
    await c.refresh()
    editing.value = false
    confirm.value = undefined
    source.value = s.cloud.playlists.find(x => x.id === p.id)
    if (source.value) configure(source.value, false)
    s.notice = 'Biblioteca actualizada.'
  })
}
</script>
<template>
  <div class="of-stack of-library" :class="{ 'of-form': source || !list, 'of-sharing': source && permissions && !editing }">
    <button v-if="!modal || source" class="of-link" @click="back"><ArrowLeft :size="17"/> {{ source && !list && !props.source && !(permissions && linked) ? 'Mis playlists' : 'Volver' }}</button>
    <template v-if="source">
      <div class="of-share-heading">
        <CatalogCover :id="source.id" :video="tracks[0]?.videoId" :artwork="tracks[0]?.artwork"/>
        <div class="of-grow">
          <span class="of-kicker">{{ editing ? 'Biblioteca privada' : permissions ? linked ? 'Editar permisos' : 'Compartir playlist' : audience(linked) }}</span>
          <h2>{{ source.name }}</h2>
          <p class="of-hint">{{ tracks.length }} {{ tracks.length === 1 ? 'canción' : 'canciones' }} · {{ linked ? 'Actualización automática' : 'Solo del catálogo' }}</p>
        </div>
      </div>
      <form v-if="editing" class="of-stack" @submit.prevent="savePrivate()">
        <label>Nombre de la lista<input v-model="name" maxlength="100" required></label>
        <div v-for="(key, i) in privateItems" :key="key" class="of-row">
          <span class="of-grow">{{ tracks.find(t => trackKey(t) === key)?.title }}</span>
          <button type="button" class="of-icon" aria-label="Subir canción" :disabled="!i" @click="move(i, -1)"><ArrowUp :size="18"/></button>
          <button type="button" class="of-icon" aria-label="Bajar canción" :disabled="i === privateItems.length - 1" @click="move(i, 1)"><ArrowDown :size="18"/></button>
          <button type="button" class="of-icon" aria-label="Quitar canción" @click="privateItems.splice(i,1)"><X :size="18"/></button>
        </div>
        <button class="of-primary" :disabled="s.busy">Guardar lista</button>
        <button type="button" class="of-link of-danger" @click="confirm = 'deletePrivate'">Eliminar lista privada</button>
      </form>
      <p v-else-if="offline" class="of-note">Estás viendo una copia de este equipo. Vuelve a conectarte para editarla o compartirla.</p>
      <template v-else>
        <button v-if="!local" class="of-link" @click="editing = true"><Pencil :size="16"/> Editar copia privada</button>
        <template v-if="permissions">
          <AudiencePicker v-model="rule" label="Quién puede abrirla" :client="c" playlist visual @identified="(id, name) => names[id] = name"/>
          <p v-if="s.me?.visibility === 'private' && rule.audience !== 'onlyMe'" class="of-note"><LockKeyhole :size="17"/> Tu cuenta es privada. El acceso se limita a tus seguidores aprobados dentro del grupo que elijas.</p>
          <details class="of-extra">
            <summary><SlidersHorizontal :size="19"/><span class="of-grow"><strong>Más opciones</strong><small>{{ details }}</small></span><ChevronDown :size="18"/></summary>
            <div class="of-extra-body">
              <label class="of-line">
                <Eye v-if="rule.listed" :size="18"/><EyeOff v-else :size="18"/>
                <span class="of-grow">Mostrar en mi perfil</span><input v-model="rule.listed" type="checkbox">
              </label>
              <label class="of-line"><Bookmark :size="18"/><span class="of-grow">Permitir que la sigan</span><input v-model="rule.follow" type="checkbox"></label>
              <label class="of-line"><Copy :size="18"/><span class="of-grow">Quién puede copiarla</span>
                <select v-model="rule.copy" aria-label="Quién puede copiarla">
                  <option value="none">Nadie</option><option value="members">Con cuenta y acceso</option><option value="readers">Todos con acceso, incluso invitados</option>
                </select>
              </label>
              <p v-if="rule.copy !== 'none'" class="of-hint">Las copias se conservan aunque dejes de compartir la playlist.</p>
              <PermissionPreview v-if="s.me" :me="s.me" :visibility="s.me.visibility" :names="names" :rule="rule"/>
            </div>
          </details>
          <button v-if="confirm !== 'remove'" :class="rule.audience === 'onlyMe' && linked ? 'of-outline of-danger' : 'of-primary'"
            :disabled="s.busy || !canPublish" @click="submit">
            <Check v-if="linked" :size="18"/><Share2 v-else :size="17"/>
            {{ linked ? rule.audience === 'onlyMe' ? 'Dejar de compartir' : 'Guardar permisos' : 'Compartir playlist' }}
          </button>
          <p v-if="!linked" class="of-hint of-catalog-note"><LockKeyhole :size="15"/> Los archivos locales se quedan en este dispositivo.</p>
          <button v-if="linked && rule.audience !== 'onlyMe' && confirm !== 'remove'" class="of-link of-danger" @click="confirm = 'remove'">Dejar de compartir</button>
        </template>
        <div v-else-if="linked" class="of-actions of-shared-tools">
          <ShareLink :client="c" kind="playlist" :item="linked" quick/>
          <ShareLink :client="c" kind="playlist" :item="linked" compact/>
          <button class="of-chip" @click="permissions = true; showTracks = false"><SlidersHorizontal :size="17"/> Permisos</button>
          <button class="of-chip" :disabled="!tracks.length" @click="play(tracks)"><Play :size="16" fill="currentColor"/> Reproducir</button>
        </div>
      </template>
    </template>
    <template v-else-if="selected">
      <div class="of-share-heading of-album-head">
        <CatalogCover :id="selected.id" :video="tracks[0]?.videoId" :artwork="tracks[0]?.artwork"/>
        <div class="of-grow">
          <span class="of-kicker">{{ self ? audience(selected) : 'Playlist compartida' }}</span>
          <h2>{{ selected.name }}</h2>
          <p class="of-hint">{{ selected.count }} {{ selected.count === 1 ? 'canción' : 'canciones' }}{{ total }} · Actualización automática</p>
        </div>
      <div class="of-actions">
        <button class="of-primary" @click="play(tracks)"><Play :size="16" fill="currentColor"/> Reproducir</button>
        <button v-if="tracks.length > 1" class="of-chip" :disabled="s.busy" @click="shuffle"><Shuffle :size="17"/> Aleatorio</button>
        <button v-if="self" class="of-chip" @click="manage(selected)"><Pencil :size="16"/> Permisos</button>
        <button v-if="selected.canFollow || selected.following" class="of-chip" @click="subscribe(selected)"><Bookmark :size="16"/>{{ selected.following ? 'Dejar de seguir' : 'Seguir playlist' }}</button>
        <button v-if="selected.canCopy && !self" class="of-chip" @click="confirm = 'copy'"><Copy :size="16"/> Guardar copia</button>
        <ShareLink :client="c" kind="playlist" :item="selected" quick/>
        <ShareLink :client="c" kind="playlist" :item="selected" compact/>
        <button v-if="!self" class="of-icon" aria-label="Denunciar playlist" @click="emit('report',selected)"><Flag :size="18"/></button>
        <button v-else class="of-link of-danger" @click="confirm = 'remove'">Retirar</button>
      </div>
      </div>
    </template>
    <section v-else-if="list && lastFailure" class="of-empty">
      <ListMusic :size="32"/>
      <h2>No se pudo abrir la playlist</h2>
      <p>{{ unavailable ? 'Puede que se haya retirado o que ya no tengas acceso.' : 'Vuelve a comprobar la conexión antes de intentarlo de nuevo.' }}</p>
      <button class="of-chip" :disabled="s.busy" @click="c.run(refresh)">Volver a comprobar</button>
    </section>
    <div v-if="confirm" class="of-note of-stack">
      <p>{{ confirm === 'copy' ? s.otherLibrary ? 'Se guardará una copia en tu biblioteca privada de la cuenta.' : 'Se guardará una copia propia en este dispositivo. Permanecerá en su biblioteca aunque cierres sesión.' : confirm === 'deletePrivate' ? 'Se eliminará la lista privada de la cuenta.' : 'La publicación dejará de estar disponible. Las copias autorizadas se conservarán.' }}</p>
      <div class="of-actions">
        <button class="of-primary" :disabled="s.busy" @click="confirm === 'copy' ? copy(selected!) : confirm === 'remove' ? withdraw((linked || selected)!) : savePrivate(true)">Confirmar</button>
        <button class="of-link" @click="confirm = undefined">Cancelar</button>
      </div>
    </div>
    <button v-if="source && !editing && permissions && !offline" class="of-line of-review-tracks" :aria-expanded="showTracks" @click="showTracks = !showTracks">
      <ListMusic :size="19"/><span class="of-grow">{{ showTracks ? 'Ocultar canciones' : 'Revisar canciones' }}</span><ChevronDown :size="17"/>
    </button>
    <div v-if="(selected || source) && !editing && (!source || !permissions || showTracks || offline)">
      <div v-if="selected && !source" class="of-track-tools">
        <label class="of-filter"><Search :size="17"/><input v-model="filter" type="search" aria-label="Buscar en esta colección" placeholder="Buscar en esta colección"></label>
        <small>{{ rows.length }} {{ rows.length === 1 ? 'canción' : 'canciones' }}</small>
      </div>
      <div class="of-track-grid of-track-labels" aria-hidden="true">
        <span>#</span><span>Título</span><span>Duración</span><span>Artista</span><span>Álbum</span>
      </div>
      <button v-for="{ song: t, index: i } in rows" :key="t.videoId" class="of-row of-track of-track-grid" @click="play(tracks, i)">
        <span class="of-number">{{ i + 1 }}</span>
        <span class="of-track-title">
          <CatalogCover :id="t.videoId" :video="t.videoId" :artwork="t.artwork"/>
          <span class="of-grow"><strong>{{ t.title }}</strong><small>{{ t.artists.join(', ') }}</small></span>
        </span>
        <span>{{ clock(t.duration) }}</span><span class="of-artist">{{ t.artists.join(', ') || '—' }}</span><span class="of-album">{{ t.album || '—' }}</span>
        <Play :size="16"/>
      </button>
      <p v-if="filter && !rows.length" class="of-hint">No hay coincidencias en esta playlist.</p>
    </div>
    <template v-else-if="!list && !source">
      <h2 v-if="!modal">Tu música</h2>
      <p v-if="props.source && !localSource && !s.locked && !offline" class="of-note" role="status">No se puede compartir esta playlist. Comprueba que siga en la biblioteca y tenga canciones del catálogo. Las listas de archivos locales son privadas.</p>
      <p v-if="offline" class="of-note">Última copia guardada en este equipo. Solo podrás escuchar música que tengas disponible sin conexión.</p>
      <div class="of-tabs">
        <button :aria-pressed="tab === 'lists'" @click="tab = 'lists'">Playlists</button>
        <button :aria-pressed="tab === 'favorites'" @click="tab = 'favorites'">Favoritos</button>
        <button :aria-pressed="tab === 'albums'" @click="tab = 'albums'">Álbumes</button>
      </div>
      <p v-if="s.locked" class="of-note">Desbloquea tu biblioteca privada desde tu perfil.</p>
      <template v-if="tab === 'lists'">
        <template v-if="subscriptions.length && !offline">
          <h3>Playlists que sigues</h3>
          <button v-for="p in subscriptions" :key="p.id" class="of-row" @click="emit('open', p.id)"><CatalogCover :id="p.id" :video="p.firstVideo"/><span class="of-grow">{{ p.name }}</span><small>{{ p.count }} canciones</small></button>
        </template>
        <h3 v-if="s.me && !s.otherLibrary">En este dispositivo</h3>
        <p v-if="s.me && !s.otherLibrary && !offline" class="of-hint">Elige una playlist para compartirla o cambiar quién puede abrirla.</p>
        <div v-for="p in s.local.playlists" :key="p.id" class="of-list-entry">
          <button class="of-row" @click="configure(p, true)">
            <CatalogCover :id="p.id" :video="p.trackIds[0]?.slice(8)"/><span class="of-grow"><strong>{{ p.name }}</strong><small>{{ p.trackIds.length }} {{ p.trackIds.length === 1 ? 'canción' : 'canciones' }} · {{ audience(publication(p.id)) }}</small></span>
            <span v-if="!offline && !publication(p.id)" class="of-list-invite"><Share2 :size="16"/> Compartir</span>
            <ChevronRight v-else :size="17"/>
          </button>
          <ShareLink v-if="!offline && publication(p.id)" :client="c" :item="publication(p.id)!" kind="playlist" quick compact/>
        </div>
        <p v-if="!s.local.playlists.length && !elsewhere.length" class="of-hint">Crea una playlist en tu biblioteca y añade música del catálogo.</p>
        <template v-if="elsewhere.length">
          <h3>En tu cuenta</h3>
          <div v-for="p in elsewhere" :key="'cloud-' + p.id" class="of-list-entry">
            <button class="of-row" @click="configure(p, false)"><Cloud :size="19"/><span class="of-grow"><strong>{{ p.name }}</strong><small>{{ p.trackIds.length }} · {{ audience(publication(p.id)) }}</small></span><ChevronRight :size="17"/></button>
            <ShareLink v-if="!offline && publication(p.id)" :client="c" :item="publication(p.id)!" kind="playlist" quick compact/>
          </div>
        </template>
      </template>
      <div v-else-if="tab === 'favorites'">
        <p v-if="!favorites.length" class="of-hint">Todavía no hay favoritos del catálogo.</p>
        <button v-for="(t, i) of favorites" :key="t.videoId" class="of-row" @click="play(favorites, i)"><Heart :size="18"/><span class="of-grow"><strong>{{ t.title }}</strong><small>{{ t.artists.join(', ') }}</small></span><Play :size="16"/></button>
      </div>
      <div v-else>
        <p v-if="!s.cloud.savedAlbums.length" class="of-hint">Tus álbumes guardados aparecerán aquí.</p>
        <button v-for="album in s.cloud.savedAlbums" :key="album.id" class="of-row" @click="play(album.songs)"><Music2 :size="18"/><span class="of-grow">{{ album.title }}</span><small>{{ album.songs.length }} canciones</small><Play :size="16"/></button>
      </div>
    </template>
  </div>
</template>
