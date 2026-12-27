<script setup lang="ts">
import { computed, onMounted, onBeforeUnmount, ref, watch } from 'vue'
import { ArrowLeft, Music2, Play, Plus, Copy, Flag, Link2, Eye, EyeOff, Bookmark, Check, Cloud, Share2, Pencil, Heart, ListMusic, ArrowUp, ArrowDown, X } from '@lucide/vue'
import { catalog, listSnapshot, playlistTracks, trackKey, type CatalogList } from '../shared/catalog'
import { playlistId, randomId } from '../shared/vault'
import type { Publication, PublicationSummary, ListPolicy } from '../shared/policy'
import type { SocialController } from './controller'
import type { YouTubeSong } from '../../shared/types/music'
import { errorMessage, shareOrCopy } from './host'
import { shareText } from '../shared/links'
import { SocialError } from './transport'
import AudiencePicker from './AudiencePicker.vue'
import PermissionPreview from './PermissionPreview.vue'
const names = ref<Record<string, string>>({})
const props = defineProps<{ client: SocialController, list?: string, source?: string }>()
const emit = defineEmits<{ back: [], open: [id: string], report: [p: Publication], auth: [] }>()
const c = props.client, s = c.state
const selected = ref<Publication>()
const source = ref<CatalogList>()
const local = ref(false)
const linked = ref<Publication>()
const rule = ref<ListPolicy>({ audience: 'onlyMe', selected: [], copy: 'none', listed: true, follow: true })
const subscriptions = ref<PublicationSummary[]>([])
const confirm = ref<'copy'|'remove'|'deletePrivate'>()
const tab = ref<'lists'|'favorites'|'albums'>('lists')
const unavailable = ref(false)
const lastFailure = ref('')
const manual = ref('')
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
let timer: ReturnType<typeof setInterval>
let revision = 0
function clearPublication() {
  selected.value = undefined
  manual.value = ''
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
async function refresh() {
  const current = ++revision
  try {
    if (props.list) {
      const p = await c.request<Publication>('playlist', { id: props.list })
      if (current === revision && s.foreground) showPublication(p)
    } else if (!offline.value) {
      subscriptions.value = await c.request('subscriptions')
      if (props.source && !source.value && !s.locked) {
        const p = localSource.value
        if (p) await configure(p, true)
      }
    }
  } catch (e) {
    if (current !== revision) return
    clearPublication()
    subscriptions.value = []
    unavailable.value = !!props.list && e instanceof SocialError && [403, 404].includes(e.status)
    s.error = lastFailure.value = errorMessage(e)
  }
}
watch(() => s.foreground, foreground => {
  if (source.value) return
  if (!foreground) { revision++; clearPublication(); subscriptions.value = [] }
  else void refresh()
})
onMounted(() => {
  if (s.foreground) void refresh()
  timer = setInterval(() => {
    if (s.foreground && !unavailable.value && !s.busy && !source.value) void refresh()
  }, 20000)
})
onBeforeUnmount(() => { clearInterval(timer); revision++ })
async function configure(p: CatalogList, fromLocal: boolean, known?: Publication) {
  linked.value = known
  const link = s.me?.lists?.find(row => row.source === p.id)
  if (!offline.value && !known && link) linked.value = await c.request<Publication>('playlist', { id: link.id })
  rule.value = linked.value?.rule || { audience: 'onlyMe', selected: [], copy: 'none', listed: true, follow: true }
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
  void c.run(() => configure(found, !!localList, p))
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
    const p = await c.request<Publication>('playlist/publish', { id: linked.value?.id, version: linked.value?.version, source: list.id, name: list.name,
      rule: rule.value, songs: tracks.value }, randomId())
    await c.refresh()
    s.notice = 'Lista compartida. Los archivos locales quedan fuera.'
    emit('open', p.id)
  })
}
function withdraw(p: Publication) {
  void c.run(async () => {
    await c.request('playlist/withdraw', { id: p.id, version: p.version }, randomId())
    await c.refresh()
    s.notice = 'Se retiró la publicación. La lista original sigue en tu biblioteca.'
    emit('back')
  })
}
function subscribe(p: Publication) {
  void c.run(async () => {
    await c.request('playlist/subscribe', { id: p.id, enabled: !p.following }, randomId())
    await c.refresh()
    await refresh()
  })
}
function copy(p: Publication) {
  void c.run(async () => {
    const live = await c.request<Publication>('playlist/copy', { id: p.id, version: p.version })
    const uuid = playlistId()
    const value = catalog({ songs: live.songs, playlists: [{ id: uuid, name: live.name, trackIds: live.songs.map(trackKey) }] })
    if (s.me && s.otherLibrary) await c.synchronize({ edit: current => catalog({
      ...current, songs: [...current.songs, ...value.songs], playlists: [...current.playlists, ...value.playlists],
    }) })
    else { await c.host.save(value); c.libraryChanged() }
    confirm.value = undefined
    s.notice = 'Copia privada guardada en tu biblioteca.'
  })
}
function share(p: Publication) {
  void c.run(async () => {
    const text = shareText(c.transport.origin, 'playlist', p.id)
    const done = await shareOrCopy(text, p.name)
    if (done === 'copied') s.notice = 'Referencia copiada. Pégala en la búsqueda de Amigos.'
    if (done === 'manual') manual.value = text
  })
}
function play(items: YouTubeSong[], index = 0) {
  if (!props.list || source.value) { c.host.play(items, index); return }
  void c.run(async () => {
    const p = await c.request<Publication>('playlist', { id: props.list })
    const n = p.songs.findIndex(x => x.videoId === items[index]?.videoId)
    showPublication(p)
    if (n < 0) throw new Error('Esta canción ya no está en la lista.')
    c.host.play(p.songs, n)
  })
}
function back() {
  if (editing.value) editing.value = false
  else if (source.value && !props.source) source.value = undefined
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
    if (source.value) await configure(source.value, false)
    s.notice = 'Biblioteca actualizada.'
  })
}
</script>
<template>
  <div class="of-stack">
    <button class="of-link" @click="back"><ArrowLeft :size="17"/> {{ source && !list ? 'Mis playlists' : 'Volver' }}</button>
    <template v-if="source">
      <h2>{{ source.name }}</h2>
      <p class="of-hint">{{ tracks.length }} canciones del catálogo. Los archivos locales, incluso su número, permanecen ocultos.</p>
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
        <h3>Permisos de la playlist</h3>
        <AudiencePicker v-model="rule" label="Quién puede abrirla" :client="c" playlist @identified="(id, name) => names[id] = name"/>
        <label class="of-toggle"><input v-model="rule.listed" type="checkbox"> Mostrar en mi perfil</label>
        <label class="of-toggle"><input v-model="rule.follow" type="checkbox"> Permitir que la sigan</label>
        <label class="of-line">Quién puede copiarla<select v-model="rule.copy"><option value="none">Nadie</option><option value="members">Con cuenta y acceso</option><option value="readers">Todos con acceso, incluso invitados</option></select></label>
        <p v-if="s.me?.visibility === 'private'" class="of-hint">Tu cuenta privada restringe el acceso a los seguidores aprobados.</p>
        <p v-if="rule.copy !== 'none'" class="of-hint">Las copias son independientes y se conservarán incluso si retiras tu lista.</p>
        <PermissionPreview v-if="s.me" :me="s.me" :visibility="s.me.visibility" :names="names" :rule="rule"/>
        <div class="of-actions">
          <button class="of-primary" :disabled="s.busy || !tracks.length" @click="submit"><Share2 :size="17"/> {{ linked ? 'Guardar permisos' : 'Compartir playlist' }}</button>
          <button v-if="linked" class="of-link of-danger" @click="confirm = 'remove'">Dejar de compartir</button>
        </div>
      </template>
    </template>
    <template v-else-if="selected">
      <h2>{{ selected.name }}</h2>
      <label v-if="manual">Copia esta referencia en Amigos<input readonly :value="manual" @click="($event.target as HTMLInputElement).select()"></label>
      <p class="of-hint">{{ selected.count }} {{ selected.count === 1 ? 'canción' : 'canciones' }} · Actualización automática</p>
      <div class="of-actions">
        <button class="of-primary" @click="play(tracks)"><Play :size="16" fill="currentColor"/> Reproducir</button>
        <button v-if="self" class="of-chip" @click="manage(selected)"><Pencil :size="16"/> Permisos</button>
        <button v-if="selected.canFollow || selected.following" class="of-chip" @click="subscribe(selected)"><Bookmark :size="16"/>{{ selected.following ? 'Dejar de seguir' : 'Seguir playlist' }}</button>
        <button v-if="selected.canCopy && !self" class="of-chip" @click="confirm = 'copy'"><Copy :size="16"/> Guardar copia</button>
        <button class="of-icon" aria-label="Compartir referencia" @click="share(selected)"><Link2 :size="18"/></button>
        <button v-if="!self" class="of-icon" aria-label="Denunciar playlist" @click="emit('report',selected)"><Flag :size="18"/></button>
        <button v-else class="of-link of-danger" @click="confirm = 'remove'">Retirar</button>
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
    <div v-if="(selected || source) && !editing">
      <button v-for="(t, i) in tracks" :key="t.videoId" class="of-row of-track" @click="play(tracks, i)">
        <span class="of-number">{{ i + 1 }}</span><span class="of-grow"><strong>{{ t.title }}</strong><small>{{ t.artists.join(', ') }}</small></span><Play :size="17"/>
      </button>
    </div>
    <template v-else-if="!list && !source">
      <h2>Tu música</h2>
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
          <button v-for="p in subscriptions" :key="p.id" class="of-row" @click="emit('open', p.id)"><Bookmark :size="19"/><span class="of-grow">{{ p.name }}</span><small>{{ p.count }} canciones</small></button>
        </template>
        <h3 v-if="s.me && !s.otherLibrary">En este dispositivo</h3>
        <p v-if="s.me && !s.otherLibrary && !offline" class="of-hint">Elige una lista para compartirla. Solo aparecerán las canciones del catálogo.</p>
        <button v-for="p in s.local.playlists" :key="p.id" class="of-row" @click="c.run(() => configure(p, true))"><ListMusic :size="20"/><span class="of-grow">{{ p.name }}</span><small>{{ p.trackIds.length }}</small><Share2 :size="17"/></button>
        <p v-if="!s.local.playlists.length && !elsewhere.length" class="of-hint">Crea una playlist en tu biblioteca y añade música del catálogo.</p>
        <template v-if="elsewhere.length">
          <h3>En tu cuenta</h3>
          <button v-for="p in elsewhere" :key="'cloud-' + p.id" class="of-row" @click="c.run(() => configure(p, false))"><Cloud :size="19"/><span class="of-grow">{{ p.name }}</span><small>{{ p.trackIds.length }}</small></button>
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
