import { computed, onScopeDispose, ref, toRef, watch } from 'vue'
import type { YouTubeSong } from '../../../shared/types/music'
import { errorMessage } from '../../client/host'
import { SocialError } from '../../client/transport'
import { catalog, listSnapshot, playlistTracks, trackKey, type CatalogList } from '../../shared/catalog'
import type { ListPolicy, Publication, PublicationSummary } from '../../shared/policy'
import { checksum, playlistId, randomId } from '../../shared/vault'
import { whenIdle, type FormContext } from './access'
import { audiences } from './audience'
import { shareLinks } from './links'
import { actions, button, field, row, select, text, toggle, type Form, type Node, type Sheet } from './model'
import { art } from './song'

/** A playlist can hold thousands of songs and no native form recycles its rows. */
const page = 60
const songs = (n: number) => n + (n === 1 ? ' canción' : ' canciones')
const labels = { everyone: 'Todos, incluso sin cuenta', members: 'Personas con cuenta', followers: 'Seguidores', friends: 'Amigos', selected: 'Personas elegidas', onlyMe: 'Solo yo' }
const closed = (): ListPolicy => ({ audience: 'onlyMe', selected: [], copy: 'none', listed: true, follow: true })
const copyRule = (rule: ListPolicy): ListPolicy => ({ ...rule, selected: rule.selected.slice() })
function clock(value: number | null) {
  if (!value) return ''
  const seconds = Math.round(value)
  return Math.floor(seconds / 60) + ':' + String(seconds % 60).padStart(2, '0')
}

/** Twin of CollectionPanel.vue: `playlist` opens a publication, `collection` a local list and `share` the library. */
export function collectionForm(ctx: FormContext, kind: 'playlist'|'collection'|'share'): Form {
  const c = ctx.client, s = c.state
  const list = kind === 'playlist' ? ctx.list : undefined
  const origin = kind === 'collection' ? ctx.list?.toLowerCase() : undefined
  const selected = ref<Publication>(), source = ref<CatalogList>(), linked = ref<PublicationSummary>()
  const local = ref(false), permissions = ref(false), showTracks = ref(false), more = ref(false), editing = ref(false)
  const rule = ref<ListPolicy>(closed())
  const subscriptions = ref<PublicationSummary[]>([])
  const confirm = ref<'copy'|'remove'|'deletePrivate'>()
  const tab = ref<'lists'|'favorites'|'albums'>('lists')
  const unavailable = ref(false), failure = ref('')
  const name = ref(''), draft = ref<string[]>([])
  const filter = ref(''), limit = ref(page)
  const report = ref<Publication>(), reason = ref('')
  const picker = audiences(c), links = shareLinks(ctx, 'playlist')
  let revision = 0, indexTag: string | undefined

  const publication = (id: string) => s.me?.lists?.find(item => item.source === id)
  const offline = () => !s.me || !s.online
  const localSource = () => s.local.playlists.find(p => p.id === origin)
  const tracks = computed(() => source.value ? playlistTracks(local.value ? s.local : s.cloud, source.value) : selected.value?.songs || [])
  const favorites = computed(() => playlistTracks(s.cloud, { id: '', name: '', trackIds: s.cloud.favorites }))
  const elsewhere = computed(() => {
    const here = new Map(s.local.playlists.map(p => [p.id, listSnapshot(p)]))
    return s.cloud.playlists.filter(p => here.get(p.id) !== listSnapshot(p))
  })
  const own = () => !!s.me && selected.value?.owner === s.me.id
  function audience(p?: PublicationSummary) {
    if (!p?.rule) return 'Privada'
    const group = p.rule.audience
    return s.me?.visibility === 'private' && ['everyone', 'members', 'followers'].includes(group) ? 'Seguidores aprobados' : labels[group]
  }
  function clearSubscriptions() { indexTag = undefined; subscriptions.value = [] }
  function clearPublication() { selected.value = undefined; if (!source.value) confirm.value = undefined }
  function settle() {
    if (failure.value && s.error === failure.value) s.error = ''
    failure.value = ''
  }
  function failed(e: unknown) {
    clearPublication()
    clearSubscriptions()
    unavailable.value = !!list && e instanceof SocialError && [403, 404].includes(e.status)
    s.error = failure.value = errorMessage(e)
  }
  async function live(copyVersion?: number) {
    if (!list || !s.foreground) return
    const current = ++revision
    try {
      const p = await c.readPlaylist(list, copyVersion)
      if (current !== revision || !s.foreground || s.lost) return
      // A confirmation applies to one revision. Reconfirm even when a newer revision still permits copying.
      if (selected.value?.version !== p.version || confirm.value === 'copy' && !p.canCopy) confirm.value = undefined
      selected.value = p
      settle()
      unavailable.value = false
      return p
    } catch (e) { if (current === revision) failed(e) }
  }
  async function refresh() {
    if (list) { await live(); return }
    const current = ++revision
    try {
      if (origin && !source.value && !s.locked) {
        const p = localSource()
        if (p) configure(p, true)
      }
      if (source.value || tab.value !== 'lists' || !s.me?.subscriptions.length || !s.foreground) { clearSubscriptions(); return }
      const result = await c.readSubscriptions(indexTag)
      if (current !== revision || !s.foreground || s.lost) return
      if (result.items) subscriptions.value = result.items
      indexTag = result.tag
      settle()
    } catch (e) { if (current === revision) failed(e) }
  }
  function suspend() { revision++; clearPublication(); clearSubscriptions() }
  watch([selected, subscriptions], () => { s.watchedLists = selected.value ? [selected.value] : subscriptions.value })
  watch(() => s.lost, lost => { if (lost && !source.value) suspend() })
  watch(() => s.resumed, () => { if (!source.value && s.foreground) void refresh() })
  watch(() => s.frame, frame => {
    if (!frame?.changes?.length || source.value || !s.foreground) return
    if (list ? frame.changes.includes(list) : subscriptions.value.some(item => frame.changes!.includes(item.id))) { suspend(); void refresh() }
  })
  watch(() => s.foreground, foreground => {
    if (source.value) return
    if (!foreground) suspend()
    else void refresh()
  })
  watch([tab, () => s.me?.subscriptions.join(',')], () => { if (!list && !source.value && s.foreground) void refresh() })
  // The library of this device can arrive after the form opens.
  watch(() => s.local, () => { if (origin && !source.value && s.foreground) void refresh() })
  watch([tab, filter, () => source.value?.id || selected.value?.id, showTracks, editing], () => { limit.value = page })
  watch(() => source.value?.id || selected.value?.id, () => { filter.value = '' })
  onScopeDispose(() => { revision++; links.close(); s.watchedLists = [] })

  function configure(p: CatalogList, here: boolean, known?: Publication) {
    clearSubscriptions()
    revision++
    linked.value = known || publication(p.id)
    permissions.value = !linked.value || !!known
    showTracks.value = more.value = editing.value = false
    rule.value = linked.value?.rule ? copyRule(linked.value.rule) : closed()
    local.value = here
    source.value = p
    name.value = p.name
    draft.value = p.trackIds.slice()
  }
  function manage(p: Publication) {
    const here = s.local.playlists.find(item => item.id === p.source)
    const found = here || s.cloud.playlists.find(item => item.id === p.source)
    if (!found) { s.error = 'Abre la biblioteca donde se creó esta lista para editarla.'; return }
    configure(found, !!here, p)
  }
  const canPublish = () => rule.value.audience === 'onlyMe' ? !!linked.value :
    !!tracks.value.length && (rule.value.audience !== 'selected' || !!rule.value.selected.length)
  const submit = () => c.run(async () => {
    const target = source.value
    if (!s.me || !target) return
    if (rule.value.audience === 'onlyMe') {
      if (linked.value) confirm.value = 'remove'
      else s.notice = 'Esta lista ya es privada.'
      return
    }
    const reuse = linked.value?.compact && linked.value.fingerprint === await checksum(listSnapshot(target))
    const p = await c.mutate<PublicationSummary>('playlist/publish', { id: linked.value?.id, version: linked.value?.version, source: target.id, name: target.name,
      rule: copyRule(rule.value), songs: reuse ? tracks.value.map(t => t.videoId) : tracks.value }, randomId())
    s.notice = linked.value ? 'Permisos guardados.' : 'Playlist compartida. Ya puedes copiar el enlace.'
    linked.value = p
    permissions.value = showTracks.value = false
  })
  const withdraw = (p: PublicationSummary) => c.run(async () => {
    await c.mutate('playlist/withdraw', { id: p.id, version: p.version }, randomId())
    confirm.value = undefined
    await ctx.go('back')
    s.notice = 'Se retiró la publicación. La lista original sigue en tu biblioteca.'
  })
  const subscribe = (p: Publication) => c.run(async () => {
    await c.mutate('playlist/subscribe', { id: p.id, enabled: !p.following }, randomId())
    await refresh()
  })
  const copy = (p: Publication) => c.run(async () => {
    const authorized = await live(p.version)
    if (!authorized) return
    const value = catalog({ songs: authorized.songs, playlists: [{ id: playlistId(), name: authorized.name, trackIds: authorized.songs.map(trackKey) }] })
    if (s.me && s.otherLibrary) await c.synchronize({ edit: current => catalog({
      ...current, songs: [...current.songs, ...value.songs], playlists: [...current.playlists, ...value.playlists] }) })
    else { await c.host.save(value); c.libraryChanged() }
    confirm.value = undefined
    s.notice = 'Copia privada guardada en tu biblioteca.'
  })
  function play(items: YouTubeSong[], index = 0) {
    if (!list || source.value) { c.host.play(items, index); return }
    return c.run(async () => {
      const p = await live()
      if (!p) return
      const n = p.songs.findIndex(x => x.videoId === items[index]?.videoId)
      if (n < 0) throw new Error('Esta canción ya no está en la lista.')
      c.host.play(p.songs, n)
    })
  }
  const shuffle = () => c.run(async () => {
    const p = await live()
    if (!p?.songs.length) return
    const order = p.songs.slice()
    for (let i = order.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1)), item = order[i]!
      order[i] = order[j]!
      order[j] = item
    }
    c.host.play(order, 0)
  })
  const savePrivate = (remove = false) => c.run(async () => {
    const p = source.value
    if (!p) return
    const title = name.value.trim(), trackIds = draft.value.slice()
    if (!remove && !title) throw new Error('Escribe el nombre de la lista.')
    await c.synchronize({ source: p, edit: current => ({ ...current, playlists: remove ? current.playlists.filter(x => x.id !== p.id) :
      current.playlists.map(x => x.id === p.id ? { ...x, name: title, trackIds } : x) }) })
    await c.refresh()
    editing.value = false
    confirm.value = undefined
    source.value = s.cloud.playlists.find(x => x.id === p.id)
    if (source.value) configure(source.value, false)
    s.notice = 'Biblioteca actualizada.'
  })
  const sendReport = () => c.run(async () => {
    const text = reason.value.trim()
    if (text.length < 3) throw new Error('Cuenta qué ocurre en al menos tres caracteres.')
    await c.request('report', { owner: report.value!.owner, id: report.value!.id, kind: 'playlist', reason: text })
    report.value = undefined
    s.notice = 'Denuncia enviada a revisión.'
  })
  function move(i: number, amount: number) {
    const next = draft.value.slice(), [item] = next.splice(i, 1)
    if (item) next.splice(i + amount, 0, item)
    draft.value = next
  }
  function back() {
    if (links.shown()) { links.close(); return }
    if (report.value) { if (!s.busy) report.value = undefined; return }
    if (confirm.value) { if (!s.busy) confirm.value = undefined; return }
    if (editing.value) editing.value = false
    else if (source.value && permissions.value && linked.value?.rule) {
      rule.value = copyRule(linked.value.rule)
      permissions.value = false
    } else if (source.value && !origin) {
      source.value = linked.value = undefined
      void refresh()
    } else ctx.go('back')
  }

  const rest = (total: number) => total > limit.value ? [button('more', 'Ver más', () => { limit.value += page })] : []
  function trackRows(items: YouTubeSong[], searchable = false): Node[] {
    const term = filter.value.trim().toLowerCase(), out: Node[] = []
    if (searchable) out.push(field('filter', 'Buscar en esta colección', filter, { input: 'search', max: 120 }))
    const found = items.map((song, index) => ({ song, index })).filter(({ song }) =>
      !searchable || !term || [song.title, ...song.artists, song.album].join(' ').toLowerCase().includes(term))
    for (const { song, index } of found.slice(0, limit.value)) out.push(row('track.' + index, song.title, () => play(items, index),
      { detail: [song.artists.join(', '), clock(song.duration)].filter(Boolean).join(' · '), art: art(song), icon: 'music', end: 'play' }))
    if (searchable && term && !found.length) out.push(text('noMatch', 'No hay coincidencias en esta playlist.', 'hint', { live: true }))
    return [...out, ...rest(found.length)]
  }
  function editor(disabled: boolean): Node[] {
    const titles = new Map(tracks.value.map(t => [trackKey(t), t]))
    return [
      field('name', 'Nombre de la lista', name, { max: 100 }),
      ...draft.value.slice(0, limit.value).map((key, i): Node => ({ kind: 'row', key: 'edit.' + key, label: titles.get(key)?.title ?? 'Canción', detail: titles.get(key)?.artists.join(', '), art: art(titles.get(key)), icon: 'music', actions: [
        { key: 'up.' + key, label: 'Subir canción', icon: 'up', disabled: disabled || !i, run: () => move(i, -1) },
        { key: 'down.' + key, label: 'Bajar canción', icon: 'down', disabled: disabled || i === draft.value.length - 1, run: () => move(i, 1) },
        { key: 'drop.' + key, label: 'Quitar canción', icon: 'close', disabled, run: () => { draft.value = draft.value.filter(id => id !== key) } }] })),
      ...rest(draft.value.length),
      button('submit', 'Guardar lista', () => savePrivate(), { tone: 'primary', icon: 'check', submit: true, disabled }),
      button('erase', 'Eliminar lista privada', () => { confirm.value = 'deletePrivate' }, { tone: 'danger', icon: 'trash', disabled }),
    ]
  }
  function sharing(disabled: boolean): Node[] {
    const closing = rule.value.audience === 'onlyMe', summary = [rule.value.listed ? 'En tu perfil' : 'Fuera del perfil', rule.value.follow ? 'Se puede seguir' : 'Sin seguimiento',
      rule.value.copy === 'none' ? 'Sin copias' : rule.value.copy === 'members' ? 'Copias con cuenta' : 'Copias con acceso'].join(' · ')
    const out = picker.nodes('audience', 'Quién puede abrirla', rule.value, true)
    if (s.me!.visibility === 'private' && !closing) out.push(text('approved', 'Tu cuenta es privada. El acceso se limita a tus seguidores aprobados dentro del grupo que elijas.', 'note'))
    out.push(row('options', 'Más opciones', () => { more.value = !more.value }, { detail: summary, icon: 'eye', end: more.value ? 'up' : 'down' }))
    if (more.value) {
      out.push(toggle('listed', 'Mostrar en mi perfil', toRef(rule.value, 'listed')), toggle('follow', 'Permitir que la sigan', toRef(rule.value, 'follow')),
        select('copy', 'Quién puede copiarla', toRef(rule.value, 'copy'), [{ value: 'none', label: 'Nadie' }, { value: 'members', label: 'Con cuenta y acceso' }, { value: 'readers', label: 'Todos con acceso, incluso invitados' }]))
      if (rule.value.copy !== 'none') out.push(text('copyHint', 'Las copias se conservan aunque dejes de compartir la playlist.', 'hint'))
      out.push(picker.preview('preview', { me: s.me!, visibility: s.me!.visibility, rule: rule.value }))
    }
    const stopping = closing && !!linked.value
    out.push(button('submit', linked.value ? closing ? 'Dejar de compartir' : 'Guardar permisos' : 'Compartir playlist', submit,
      { tone: stopping ? 'danger' : 'primary', icon: linked.value ? 'check' : 'share', disabled: disabled || !canPublish() }))
    if (!linked.value) out.push(text('catalogHint', 'Los archivos locales se quedan en este dispositivo.', 'hint'))
    if (linked.value && !closing) out.push(button('withdraw', 'Dejar de compartir', () => { confirm.value = 'remove' }, { tone: 'danger', disabled }))
    return out
  }
  function opened(p: CatalogList, disabled: boolean): Node[] {
    const out: Node[] = [{ kind: 'cover', key: 'cover', art: art(tracks.value[0]), text: editing.value ? 'Biblioteca privada' : permissions.value ? linked.value ? 'Editar permisos' : 'Compartir playlist' : audience(linked.value),
      detail: songs(tracks.value.length) + ' · ' + (linked.value ? 'Actualización automática' : 'Solo del catálogo') }]
    if (editing.value) return [...out, ...editor(disabled)]
    if (offline()) return [...out, text('offline', 'Estás viendo una copia de este equipo. Vuelve a conectarte para editarla o compartirla.', 'note'), ...trackRows(tracks.value)]
    if (!local.value) out.push(button('edit', 'Editar copia privada', () => { editing.value = true }, { tone: 'link', icon: 'edit', disabled }))
    if (!permissions.value && linked.value) return [...out, actions('tools', [
      { key: 'play', label: 'Reproducir', icon: 'play', tone: 'primary', disabled: !tracks.value.length, run: () => play(tracks.value) },
      links.copy('copyLink', linked.value), links.share('shareLink', linked.value),
      { key: 'permissions', label: 'Permisos', icon: 'lock', run: () => { permissions.value = true; showTracks.value = false } }]), ...trackRows(tracks.value)]
    out.push(...sharing(disabled), row('review', showTracks.value ? 'Ocultar canciones' : 'Revisar canciones', () => { showTracks.value = !showTracks.value }, { detail: songs(tracks.value.length), icon: 'music', end: showTracks.value ? 'up' : 'down' }))
    return showTracks.value ? [...out, ...trackRows(tracks.value)] : out
  }
  function published(p: Publication, disabled: boolean): Node[] {
    const mine = own()
    let total = ''
    if (!tracks.value.some(t => !t.duration)) {
      const mins = Math.round(tracks.value.reduce((sum, t) => sum + (t.duration || 0), 0) / 60)
      if (mins) total = ' · ' + (mins >= 60 ? Math.floor(mins / 60) + ' h ' : '') + mins % 60 + ' min'
    }
    return [
      { kind: 'cover', key: 'cover', art: art(tracks.value[0]), text: mine ? audience(p) : 'Playlist compartida', detail: songs(p.count) + total + ' · Actualización automática' },
      actions('tools', [
        { key: 'play', label: 'Reproducir', icon: 'play', tone: 'primary', disabled: disabled || !tracks.value.length, run: () => play(tracks.value) },
        tracks.value.length > 1 && { key: 'shuffle', label: 'Aleatorio', icon: 'shuffle', disabled, run: shuffle },
        mine && { key: 'permissions', label: 'Permisos', icon: 'lock', disabled, run: () => manage(p) },
        (p.canFollow || p.following) && { key: 'follow', label: p.following ? 'Dejar de seguir' : 'Seguir playlist', icon: 'bookmark', disabled, run: () => subscribe(p) },
        p.canCopy && !mine && { key: 'save', label: 'Guardar copia', icon: 'download', disabled, run: () => { confirm.value = 'copy' } },
        links.copy('copyLink', p), links.share('shareLink', p),
        mine ? { key: 'withdraw', label: 'Retirar', icon: 'trash', tone: 'danger', disabled, run: () => { confirm.value = 'remove' } } :
          { key: 'report', label: 'Denunciar playlist', icon: 'flag', disabled, run: () => { reason.value = ''; report.value = p } }]),
      ...trackRows(tracks.value, true),
    ]
  }
  function library(): Node[] {
    const out: Node[] = [], away = offline()
    if (origin && !localSource() && !s.locked && !away) out.push(text('missing', 'No se puede compartir esta playlist. Comprueba que siga en la biblioteca y tenga canciones del catálogo. Las listas de archivos locales son privadas.', 'note', { live: true }))
    if (away) out.push(text('offline', 'Última copia guardada en este equipo. Solo podrás escuchar música que tengas disponible sin conexión.', 'note'))
    out.push(select('tab', 'Tu música', tab, [{ value: 'lists', label: 'Playlists' }, { value: 'favorites', label: 'Favoritos' }, { value: 'albums', label: 'Álbumes' }], { segmented: true }))
    if (s.locked) out.push(text('locked', 'Desbloquea tu biblioteca privada desde tu perfil.', 'note'))
    if (tab.value === 'favorites') return [...out, ...(favorites.value.length ? trackRows(favorites.value) : [text('noFavorites', 'Todavía no hay favoritos del catálogo.', 'hint')])]
    if (tab.value === 'albums') {
      const albums = s.cloud.savedAlbums
      return [...out, ...(albums.length ? albums.slice(0, limit.value).map(a => row('album.' + a.id, a.title, () => play(a.songs), { detail: songs(a.songs.length), art: art(a.songs[0]), icon: 'music', end: 'play' })) :
        [text('noAlbums', 'Tus álbumes guardados aparecerán aquí.', 'hint')]), ...rest(albums.length)]
    }
    const entry = (p: CatalogList, here: boolean): Node => {
      const shared = publication(p.id), key = (here ? 'local.' : 'cloud.') + p.id, video = p.trackIds[0]?.slice(8)
      return row(key, p.name, () => configure(p, here), { detail: songs(p.trackIds.length) + ' · ' + audience(shared), art: video ? art({ videoId: video }) : [], icon: 'music',
        end: away || shared || !here ? 'next' : 'share', actions: !away && shared ? [links.copy(key + '.link', { id: shared.id, name: p.name })] : undefined })
    }
    if (subscriptions.value.length && !away) out.push(text('following', 'Playlists que sigues', 'heading'),
      ...subscriptions.value.map(p => row('following.' + p.id, p.name, () => ctx.go('playlist', p.id), { detail: songs(p.count), art: p.firstVideo ? art({ videoId: p.firstVideo }) : [], icon: 'music', end: 'next' })))
    if (s.me && !s.otherLibrary) {
      out.push(text('here', 'En este dispositivo', 'heading'))
      if (!away) out.push(text('hereHint', 'Elige una playlist para compartirla o cambiar quién puede abrirla.', 'hint'))
    }
    const mine = s.local.playlists.length
    out.push(...s.local.playlists.slice(0, limit.value).map(p => entry(p, true)))
    if (!mine && !elsewhere.value.length) out.push(text('noLists', 'Crea una playlist en tu biblioteca y añade música del catálogo.', 'hint'))
    if (elsewhere.value.length && mine < limit.value) out.push(text('account', 'En tu cuenta', 'heading'), ...elsewhere.value.slice(0, limit.value - mine).map(p => entry(p, false)))
    return [...out, ...rest(mine + elsewhere.value.length)]
  }
  function nodes(): Node[] {
    if (source.value) return opened(source.value, s.busy)
    if (selected.value) return published(selected.value, s.busy)
    if (!list) return library()
    return failure.value ? [
      text('failed', unavailable.value ? 'Puede que se haya retirado o que ya no tengas acceso.' : 'Vuelve a comprobar la conexión antes de intentarlo de nuevo.'),
      button('again', 'Volver a comprobar', () => c.run(refresh), { icon: 'retry', disabled: s.busy })] : [{ kind: 'progress', key: 'loading', label: 'Abriendo la playlist' }]
  }
  function sheet(): Sheet | undefined {
    if (report.value) return { key: 'report', title: 'Denunciar contenido', locked: s.busy, nodes: [
      field('reason', '¿Qué ocurre?', reason, { input: 'multiline', max: 400 }),
      ...(s.error ? [text('reportError', s.error, 'error', { live: true })] : []),
      button('reportSend', 'Enviar denuncia', sendReport, { tone: 'primary', icon: 'flag', disabled: s.busy })] }
    if (confirm.value) {
      const action = confirm.value, target = linked.value || selected.value
      return { key: 'confirm', locked: s.busy, title: action === 'copy' ? '¿Guardar una copia?' : action === 'remove' ? '¿Dejar de compartir?' : '¿Eliminar la lista?', nodes: [
        text('confirmText', action === 'copy' ? s.otherLibrary ? 'Se guardará una copia en tu biblioteca privada de la cuenta.' : 'Se guardará una copia propia en este dispositivo. Permanecerá en su biblioteca aunque cierres sesión.' :
          action === 'deletePrivate' ? 'Se eliminará la lista privada de la cuenta.' : 'La publicación dejará de estar disponible. Las copias autorizadas se conservarán.'),
        ...(s.error ? [text('confirmError', s.error, 'error', { live: true })] : []),
        button('confirmRun', 'Confirmar', () => action === 'copy' ? selected.value && copy(selected.value) : action === 'remove' ? target && withdraw(target) : savePrivate(true),
          { tone: action === 'copy' ? 'primary' : 'danger', icon: 'check', disabled: s.busy }),
        button('confirmCancel', 'Cancelar', () => { confirm.value = undefined }, { disabled: s.busy })] }
    }
    return links.sheet()
  }
  whenIdle(c, () => { if (s.foreground) return refresh() })
  return {
    view: () => ({
      title: source.value?.name ?? selected.value?.name ?? (list ? failure.value ? 'No se pudo abrir la playlist' : 'Playlist' : kind === 'share' ? 'Compartir playlist' : 'Tu música'),
      back: source.value && !list && !origin && !(permissions.value && linked.value) && !editing.value ? 'Mis playlists' : 'Volver', busy: s.busy, nodes: nodes(), sheet: sheet() }),
    back,
  }
}
