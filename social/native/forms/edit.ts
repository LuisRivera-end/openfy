import { computed, reactive, ref, toRef, type Ref } from 'vue'
import type { Anthem } from '../../shared/anthem'
import type { MediaKind, SelfProfile } from '../../shared/policy'
import { errorMessage } from '../../client/host'
import { rememberUpload } from '../../client/media'
import { SocialError } from '../../client/transport'
import { inspectJpeg } from '../../shared/jpeg'
import { base64, decode } from '../../shared/vault'
import type { FormContext } from './access'
import { button, field, row, select, slider, text, type Form, type Node, type Sheet } from './model'
import { profileSong } from './song'

const copy = <T>(value: T): T => JSON.parse(JSON.stringify(value))
/** What the picker and the encoder of each app can report. */
const failures: Record<string, string> = {
  format: 'Elige una foto, GIF o vídeo compatible de hasta 65 MB.',
  open: 'No se pudo abrir este archivo. Prueba con otra imagen o vídeo.',
  large: 'Esta imagen es demasiado grande.',
  detail: 'Demasiado detalle para este clip. Prueba con un recorte más corto.',
  hidden: 'Vuelve a abrir el editor para preparar el clip.',
}
type Encoded = { kind: MediaKind, parts: string[], poster?: string, fps: number }
function encoded(value: unknown, kind: MediaKind): Encoded | undefined {
  const v = (value ?? {}) as Partial<Encoded>
  const bytes = (part: unknown): part is string => typeof part === 'string' && part.length > 0 && part.length < 300_000
  // No app uploads a picture with the metadata of its encoder.
  const clean = (part: string) => { const data = decode(part); return base64(data.subarray(0, inspectJpeg(data, true).bytes)) }
  if (!Array.isArray(v.parts) || !v.parts.length || v.parts.length > (kind === 'banner' ? 60 : 1) || !v.parts.every(bytes)) return
  if (v.fps !== 1 && v.fps !== 10 || v.poster != null && !bytes(v.poster)) return
  try { return { kind, parts: v.parts.map(clean), poster: v.poster ? clean(v.poster) : undefined, fps: v.fps } } catch { return }
}

/** Twin of the profile editor in SettingsPanel.vue, which remains the one of the web app. */
export function editForm(ctx: FormContext): Form {
  const c = ctx.client, s = c.state
  const draft = reactive<SelfProfile>(copy(s.me!))
  const stale = ref(false)
  const picked = ref<MediaKind>('avatar')
  const dialog = ref<'menu'|'view'|'remove'|'crop'>()
  const animated = ref(false), editing = ref(false), mediaError = ref('')
  let closed = false
  const song = profileSong(c, toRef(draft, 'anthem') as Ref<Anthem | undefined>)
  const noun = computed(() => picked.value === 'avatar' ? 'foto' : 'banner')

  async function reload() {
    await c.refresh()
    delete draft.anthem
    Object.assign(draft, copy(s.me!))
    stale.value = false
  }
  async function save() {
    if (!draft.name.trim()) throw new Error('Escribe un nombre visible.')
    if (!/^[a-zA-Z0-9_]{3,24}$/.test(draft.handle)) throw new Error('El nombre de usuario admite de 3 a 24 letras, números o guiones bajos.')
    const { version, handle, name, bio, mood, anthem } = draft
    const next = await c.request<SelfProfile>('profile/update', { version, handle, name, bio, mood, anthem: anthem ?? null }).catch(e => {
      if (e instanceof SocialError && (e.code === 'conflict' || e.code === 'review')) stale.value = true
      throw e
    })
    await c.refresh(next)
    if (closed) return
    if (anthem?.videoId !== next.anthem?.videoId || (anthem?.start ?? 0) !== (next.anthem?.start ?? 0)) {
      draft.version = next.version
      throw new Error('El servicio aún no admite este fragmento. Los demás cambios se guardaron.')
    }
    ctx.go('mine')
    s.notice = 'Cambios guardados.'
  }
  function menu(value: unknown) {
    if (s.busy || editing.value || value !== 'avatar' && value !== 'banner') return
    picked.value = value
    mediaError.value = ''
    dialog.value = 'menu'
  }
  async function change(file?: Encoded) {
    const owner = s.me?.id, kind = picked.value, session = c.transport.auth
    if (!owner) return
    const current = () => !closed && s.me?.id === owner && c.transport.auth === session
    editing.value = true
    mediaError.value = ''
    try {
      let updated: SelfProfile | undefined, notice: string
      if (file) {
        const result = await c.request<{ id: string, pending: boolean, me?: SelfProfile }>('media/upload', { ...file, withMe: true })
        if (!current()) return
        updated = result.me
        // Cache the file before the new profile asks for it.
        if (!result.pending) await rememberUpload(c, owner, { ...file, id: result.id })
        notice = result.pending ? 'Archivo enviado a revisión. Mientras tanto se mantiene la versión anterior.' : 'Perfil actualizado.'
      } else {
        updated = (await c.request<{ me?: SelfProfile }>('media/remove', { kind, withMe: true })).me
        notice = kind === 'avatar' ? 'Se quitó la foto de perfil.' : 'Se quitó el banner.'
      }
      if (!current()) return
      dialog.value = undefined
      await c.refresh(updated)
      if (!current()) return
      s.notice = notice
      draft.version = s.me!.version
      draft.avatar = s.me!.avatar
      draft.banner = s.me!.banner
    } catch (e) { if (!closed) mediaError.value = errorMessage(e) }
    finally { editing.value = false }
  }
  function event(name: string, value: unknown) {
    const error = failures[(value as { error?: string } | undefined)?.error ?? '']
    if (name === 'dismiss' && dialog.value !== 'crop') {
      if (song.open.value) song.close()
      else if (!editing.value) dialog.value = undefined
    } else if (name === 'picked') {
      if (editing.value || song.open.value) return
      s.error = s.notice = mediaError.value = ''
      if (error) { dialog.value = undefined; s.error = error; return }
      animated.value = (value as { animated?: boolean } | undefined)?.animated === true
      dialog.value = 'crop'
    } else if (dialog.value !== 'crop') return
    else if (name === 'dismiss') { if (!editing.value) dialog.value = undefined }
    else if (name === 'encoding') { editing.value = true; mediaError.value = '' }
    else if (name === 'encoded' && editing.value) {
      const file = encoded(value, picked.value)
      if (error || !file) { editing.value = false; mediaError.value = error ?? failures.open!; return }
      return change(file)
    }
  }
  function sheet(): Sheet | undefined {
    if (song.open.value) return song.sheet()
    const kind = picked.value, photo = kind === 'avatar', locked = editing.value
    const problem = mediaError.value ? [text('mediaError', mediaError.value, 'error', { live: true })] : []
    const title = photo ? 'Foto de perfil' : 'Banner'
    switch (dialog.value) {
      case 'menu': return { key: 'menu', title, nodes: [
        row('mediaView', 'Ver ' + noun.value, () => { dialog.value = 'view' }, { icon: 'eye', disabled: !draft[kind] }),
        row('mediaPick', 'Elegir ' + noun.value, () => { dialog.value = undefined; ctx.pick?.(kind) }, { icon: 'image' }),
        row('mediaRemove', 'Quitar ' + noun.value, () => { dialog.value = 'remove' }, { icon: 'trash', disabled: !draft[kind] && !s.me?.pendingMedia.includes(kind) }),
        ...(photo ? [] : [text('mediaHint', 'Foto, GIF o vídeo de hasta 65 MB. Los clips se recortan a seis segundos sin sonido.', 'hint')]),
      ] }
      case 'view': return { key: 'view', title, nodes: [
        { kind: 'portrait', key: 'mediaShown', owner: draft.id, name: draft.name, [kind]: draft[kind]?.id, color: draft.mood?.color, only: kind }] }
      case 'remove': return { key: 'remove', title, locked, nodes: [
        text('mediaConfirm', '¿Quieres quitar ' + (photo ? 'tu foto de perfil' : 'tu banner') + '? También se descartará cualquier versión pendiente de revisión.'),
        ...problem,
        button('mediaDelete', 'Quitar ' + noun.value, () => change(), { tone: 'danger', icon: 'trash', disabled: locked }),
        button('mediaCancel', 'Cancelar', () => { dialog.value = undefined }, { disabled: locked }),
      ] }
      case 'crop': return { key: 'crop', title: photo ? 'Ajustar foto' : 'Ajustar banner', locked, nodes: [
        { kind: 'crop', key: 'mediaCrop', media: kind, disabled: locked, label: locked ? 'Preparando…' : s.me?.moderator ? 'Guardar ' + noun.value : 'Enviar a revisión' },
        ...(!photo && animated.value ? [text('mediaClip', 'Se guardan los primeros seis segundos sin sonido.', 'hint')] : []),
        ...problem,
      ] }
    }
  }
  function nodes(): Node[] {
    const disabled = s.busy || editing.value, mood = draft.mood, out: Node[] = []
    if (stale.value) out.push(
      text('stale', 'Hay una versión más reciente. Si actualizas, se descartarán los cambios sin guardar de esta pantalla.', 'note'),
      button('reload', 'Cargar la versión actual', () => c.run(reload), { icon: 'retry', disabled }))
    out.push({ kind: 'portrait', key: 'portrait', owner: draft.id, name: draft.name, avatar: draft.avatar?.id, banner: draft.banner?.id, color: mood?.color, disabled, run: menu })
    if (s.me?.pendingMedia.length) out.push(text('pending', 'Hay contenido pendiente de revisión.', 'note'))
    out.push(
      field('name', 'Nombre visible', toRef(draft, 'name'), { max: 48 }),
      field('handle', 'Nombre de usuario', toRef(draft, 'handle'), { input: 'handle', max: 24 }),
      field('bio', 'Biografía', toRef(draft, 'bio'), { input: 'multiline', max: 240, placeholder: 'Lo que te mueve…' }),
      ...song.nodes())
    if (mood && !draft.banner) {
      out.push(text('moodTitle', 'Fondo del perfil', 'heading'),
        { kind: 'color', key: 'color', label: 'Color del perfil', value: mood.color, run: v => { if (typeof v === 'string' && /^#[0-9a-f]{6}$/i.test(v)) mood.color = v.toLowerCase() } },
        select('effect', 'Efecto', toRef(mood, 'effect'), [{ value: 'still', label: 'Sin efecto' }, { value: 'aurora', label: 'Aurora' },
          { value: 'drift', label: 'Desplazamiento' }, { value: 'pulse', label: 'Pulso' }, { value: 'waves', label: 'Órbitas' }]))
      if (mood.effect !== 'still') out.push(
        slider('speed', 'Velocidad', toRef(mood, 'speed'), .25, 3, .25), slider('intensity', 'Intensidad', toRef(mood, 'intensity'), 0, 100, 1))
    }
    out.push(button('submit', 'Guardar perfil', () => c.run(save), { tone: 'primary', icon: 'check', submit: true, disabled }))
    return out
  }
  return {
    view: () => ({ title: 'Editar perfil', back: 'Volver', busy: s.busy || editing.value, nodes: s.me ? nodes() : [], sheet: s.me && sheet() }),
    event,
    back() {
      if (song.open.value) return song.back()
      if (!dialog.value) return ctx.go('back')
      if (!editing.value) dialog.value = undefined
    },
    dispose() { closed = true; song.open.value = false },
  }
}
