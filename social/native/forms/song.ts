import { computed, ref, watch, type Ref } from 'vue'
import type { YouTubeSong } from '../../../shared/types/music'
import { catalogArt, mergeCatalog, playlistTracks, portableSong } from '../../shared/catalog'
import { clipLength, maxStart, startOf, type Anthem } from '../../shared/anthem'
import { useProfilePreview } from '../../client/profile-preview'
import type { SocialController } from '../../client/controller'
import { button, field, row, text, type Node, type Sheet } from './model'

const page = 40
const time = (seconds: number) => Math.floor(seconds / 60) + ':' + String(Math.floor(seconds % 60)).padStart(2, '0')
export const art = (song?: Pick<YouTubeSong, 'videoId'> & { artwork?: string | null }) => !song ? [] : [...new Set([catalogArt(song.artwork),
  'https://i.ytimg.com/vi/' + song.videoId + '/hqdefault.jpg'])].filter((url): url is string => !!url)

/** Twin of ProfileSong.vue, which remains the picker of the web app. */
export function profileSong(c: SocialController, model: Ref<Anthem | undefined>) {
  const open = ref(false), query = ref(''), group = ref(''), limit = ref(page)
  const selected = ref<Anthem>(), offset = ref(0)
  const { active, failure, toggle, stop, elapsed, scrub } = useProfilePreview(c)
  const library = computed(() => {
    const { local, cloud, otherLibrary } = c.state
    return otherLibrary ? cloud : mergeCatalog(cloud, local)
  })
  const groups = computed(() => {
    const all = library.value
    return [
      { id: 'favorites', title: 'Tus favoritas', songs: playlistTracks(all, { id: '', name: '', trackIds: all.favorites }) },
      ...all.playlists.map(p => ({ id: p.id, title: p.name, songs: playlistTracks(all, p) })),
      ...all.savedAlbums.map(a => ({ id: 'album:' + a.id, title: a.title, songs: a.songs })),
    ].filter(x => x.songs.length)
  })
  const current = computed(() => groups.value.find(x => x.id === group.value))
  const term = computed(() => query.value.trim())
  const remote = ref<YouTubeSong[]>([]), cursor = ref(''), loading = ref(false), failed = ref(false)
  let generation = 0
  const matches = computed(() => {
    if (!term.value) return current.value?.songs ?? []
    const q = term.value.toLowerCase(), found = new Map<string, YouTubeSong>()
    const local = [...(c.state.otherLibrary ? [] : [c.currentCatalogSong]), ...library.value.songs, ...library.value.savedAlbums.flatMap(a => a.songs)]
    for (const s of local.map(portableSong)) {
      if (s && [s.title, ...s.artists, s.album].join(' ').toLowerCase().includes(q)) found.set(s.videoId, s)
    }
    for (const s of remote.value) if (!found.has(s.videoId)) found.set(s.videoId, s)
    return [...found.values()]
  })
  async function search() {
    if (!c.host.searchSongs || !open.value || term.value.length < 2) return
    const own = generation
    failed.value = false
    loading.value = true
    try {
      const result = await c.host.searchSongs(term.value, cursor.value || undefined)
      if (own !== generation) return
      remote.value = [...remote.value, ...result.songs.map(portableSong).filter((song): song is YouTubeSong => !!song)]
      cursor.value = result.nextCursor && result.nextCursor !== cursor.value ? result.nextCursor : ''
    } catch { if (own === generation) failed.value = true }
    finally { if (own === generation) loading.value = false }
  }
  watch([term, open], (_, __, cleanup) => {
    generation++
    remote.value = []
    cursor.value = ''
    loading.value = failed.value = false
    limit.value = page
    if (!open.value || term.value.length < 2 || !c.host.searchSongs) return
    loading.value = true
    const timer = setTimeout(search, 380)
    cleanup(() => clearTimeout(timer))
  })
  function pick(song?: Anthem) {
    stop()
    failure.value = ''
    selected.value = song
    offset.value = song ? startOf(song.videoId === model.value?.videoId ? model.value : song) : 0
  }
  function close() { pick(); open.value = false }
  function enter(id: string) { group.value = id; limit.value = page }
  function back() {
    if (selected.value) pick()
    else if (group.value && !term.value) enter('')
    else close()
  }
  function drag(value: unknown) {
    const { start, held } = (value ?? {}) as { start?: unknown, held?: unknown }
    if (!selected.value || typeof start !== 'number' || !Number.isFinite(start)) return
    offset.value = Math.min(maxStart(selected.value), Math.max(0, Math.round(start)))
    if (active.value) scrub(held === true ? undefined : offset.value)
  }
  function songRow(song: YouTubeSong, key: string, detail: string, end?: 'next'|'check') {
    return row(key, song.title, () => pick(song), { detail, art: art(song), icon: 'music', end })
  }
  function clip(song: Anthem): Node[] {
    const length = clipLength(song), max = maxStart(song), end = offset.value + length
    return [
      button('songBack', 'Volver a las canciones', () => pick(), { tone: 'link', icon: 'back' }),
      { kind: 'row', key: 'songChosen', label: song.title, detail: song.artists.join(', '), art: art(song), icon: 'music' },
      button('songPlay', active.value ? 'Detener fragmento' : 'Escuchar fragmento', () => toggle({ ...song, start: offset.value }), { icon: active.value ? 'stop' : 'play' }),
      { kind: 'clip', key: 'songClip', label: 'Inicio del fragmento', value: offset.value, max, length, duration: song.duration || length,
        elapsed: active.value ? Math.min(length, elapsed.value) : undefined, disabled: !max, run: drag,
        shown: time(offset.value) + ' – ' + time(end) },
      text('songHint', max ? 'Desliza para elegir los 30 segundos que se escucharán en tu perfil.' :
        song.duration ? 'Se usará la canción completa, de 30 segundos o menos.' : 'Se escucharán hasta 30 segundos desde el inicio.', 'hint'),
      ...(failure.value ? [text('songFailure', failure.value, 'error', { live: true })] : []),
      button('songUse', 'Usar fragmento', () => { model.value = { ...song, start: offset.value }; close() }, { tone: 'primary', icon: 'check' }),
    ]
  }
  function list(): Node[] {
    const out: Node[] = [field('songQuery', 'Buscar en tu música', query, { input: 'search', max: 120, placeholder: 'Buscar en tu música y en el catálogo' })]
    if (!term.value && !current.value) {
      if (model.value) out.push(songRow(model.value, 'songCurrent', 'Editar fragmento actual', 'next'))
      out.push(text('songLibrary', 'Tu biblioteca', 'heading'))
      for (const g of groups.value) out.push(row('group:' + g.id, g.title, () => enter(g.id), {
        detail: (g.id.startsWith('album:') ? 'Álbum' : 'Playlist') + ' · ' + g.songs.length,
        art: g.id === 'favorites' ? [] : art(g.songs[0]), icon: g.id === 'favorites' ? 'heart' : 'music', end: 'next' }))
      if (!groups.value.length) out.push(text('songEmpty', 'Busca una canción en el catálogo para empezar.', 'hint'))
      return out
    }
    if (current.value && !term.value) out.push(button('groupBack', current.value.title, () => enter(''), { tone: 'link', icon: 'back' }))
    const shown = new Map(matches.value.slice(0, limit.value).map(song => [song.videoId, song]))
    for (const song of shown.values())
      out.push(songRow(song, 'song:' + song.videoId, song.artists.join(', '), song.videoId === model.value?.videoId ? 'check' : undefined))
    if (loading.value) out.push(text('songState', 'Buscando en el catálogo…', 'hint', { live: true }))
    else if (failed.value) out.push(text('songState', 'No se pudo consultar el catálogo.', 'error', { live: true }), button('songRetry', 'Reintentar', search, { icon: 'retry' }))
    else if (!matches.value.length) out.push(text('songState', term.value.length < 2 ? 'Escribe al menos dos caracteres para buscar en el catálogo.' : 'No encontramos canciones.', 'hint', { live: true }))
    if (matches.value.length > limit.value || cursor.value && !loading.value && !failed.value)
      out.push(button('songMore', 'Ver más canciones', () => { if (matches.value.length > limit.value) limit.value += page; else return search() }))
    return out
  }
  return {
    open, back, close,
    nodes(): Node[] {
      const song = model.value
      function show() { query.value = group.value = ''; open.value = true }
      return [
        text('songTitle', 'Canción de perfil', 'heading'),
        song ? row('song', song.title, show, { detail: song.artists.join(', ') + ' · ' + time(startOf(song)) + ' – ' + time(startOf(song) + clipLength(song)), art: art(song), icon: 'music', end: 'next' })
          : row('song', 'Elegir canción', show, { icon: 'music', end: 'plus' }),
        ...(song ? [button('songRemove', 'Quitar canción de perfil', () => { model.value = undefined }, { tone: 'link', icon: 'close' })] : []),
        text('songAbout', 'Quienes puedan ver tu perfil podrán escuchar el fragmento al pulsar reproducir.', 'hint'),
      ]
    },
    sheet: (): Sheet => selected.value ? { key: 'clip', title: 'Elegir fragmento', nodes: clip(selected.value) } : { key: 'songs', title: 'Elegir canción', nodes: list() },
  }
}
