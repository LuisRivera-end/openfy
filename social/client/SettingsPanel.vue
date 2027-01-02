<script setup lang="ts">
import { onMounted, ref, computed, reactive, onBeforeUnmount } from 'vue'
import { ArrowLeft, Check, LockKeyhole, ShieldCheck, Globe, Camera, Trash2, ChevronRight, LogOut, ShieldAlert, Eye, EyeOff, ArrowDownToLine, ImagePlus } from '@lucide/vue'
import type { DeviceItem, SocialController } from './controller'
import type { SelfProfile, ListPolicy, VisibleProfile, MediaKind, Protection } from '../shared/policy'
import { signals, hidden } from '../shared/policy'
import { randomId, recoveryCode, validRecovery } from '../shared/vault'
import { encodeFile, rememberUpload, validateMedia } from './media'
import type { Crop } from './crop'
import MediaCropper from './MediaCropper.vue'
import SocialDialog from './SocialDialog.vue'
import SignOutDialog from './SignOutDialog.vue'
import './editor.css'
import { errorMessage } from './host'
import type { ConflictChoice } from '../shared/catalog'
import AudiencePicker from './AudiencePicker.vue'
import PermissionPreview from './PermissionPreview.vue'
import { SocialError } from './transport'
import { useGoogleAccess } from './google'
import Portrait from './Portrait.vue'
import ProfileSong from './ProfileSong.vue'
const props = defineProps<{ client: SocialController, start: 'edit'|'privacy'|'account'|'backup' }>()
const emit = defineEmits<{ back: [], open: [id: string], signout: [], saved: [] }>()
const c = props.client, s = c.state
const me = computed(() => s.me!)
const draft = reactive<SelfProfile>(JSON.parse(JSON.stringify(me.value)))
const page = ref<'edit'|'privacy'|'account'|'backup'|'review'|'delete'>(props.start)
const titles = { edit: 'Editar perfil', privacy: 'Privacidad', account: 'Cuenta y sesiones', backup: 'Biblioteca privada', review: 'Antes de abrir tu cuenta', delete: 'Eliminar cuenta' }
const devices = ref<DeviceItem[]>([])
const requests = ref<VisibleProfile[]>([])
const rules = ref<Record<string, { version: number, rule: ListPolicy, name: string }>>({})
const decisions = ref<Record<string, string>>({})
const names = ref<Record<string, string>>({})
const stale = ref(false)
const followers = ref<VisibleProfile[]>([])
const reviewingFollowers = ref(false)
const leaving = ref(false)
function identify(id: string, handle: string) { names.value[id] = handle }
async function reviewFollowers() {
  if (!reviewingFollowers.value) followers.value = await c.group('followers')
  reviewingFollowers.value = !reviewingFollowers.value
}
async function removeFollower(p: VisibleProfile) {
  await c.mutate('relationship', { id: p.id, version: me.value.version, change: 'remove' }, randomId())
  draft.version = me.value.version
  followers.value = followers.value.filter(row => row.id !== p.id)
  s.notice = 'Se retiró a @' + p.handle + ' de tus seguidores.'
}
async function reloadDraft() {
  await c.refresh()
  delete draft.anthem
  Object.assign(draft, JSON.parse(JSON.stringify(me.value)))
  reviewingFollowers.value = stale.value = false
  if (page.value === 'review') page.value = 'privacy'
}
const current = computed(() => devices.value.find(d => d.id === me.value?.device))
const code = ref('')
const generated = ref('')
const saved = ref(false)
const showKey = ref(false)
const existingCode = computed(() => me.value?.mode === 'advanced' && me.value?.libraryRev > 0)
const email = ref(''), password = ref(''), confirmation = ref('')
const choice = ref<'keep'|'export'|'delete'>('keep')
const exported = ref<number>()
const verifiedExport = ref(false)
const canDelete = computed(() => confirmation.value === me.value?.handle &&
  (choice.value !== 'export' || verifiedExport.value && exported.value === me.value.libraryRev))
const requiresAuth = ref(false)
const newMode = ref<Protection>()
const choices = ref<Record<string, ConflictChoice>>({})
const confirmCombine = ref(false)
const undecided = computed(() => s.conflicts.some(item => !choices.value[item.key]))
const picked = ref<MediaKind>('avatar')
const selected = ref<File>()
const avatarInput = ref<HTMLInputElement>(), bannerInput = ref<HTMLInputElement>()
const dialog = ref<'menu'|'view'|'remove'>()
const selectedName = computed(() => picked.value === 'avatar' ? 'foto' : 'banner')
const editingMedia = ref(false)
const mediaError = ref('')
const canRemove = computed(() => !!draft[picked.value] || me.value.pendingMedia.includes(picked.value))
let mounted = true
const signalsLabels = { online: 'En línea', now: 'Escuchando ahora', last: 'Última canción · 24 h' }
const effects = { still: 'Sin efecto', aurora: 'Aurora', drift: 'Desplazamiento', pulse: 'Pulso', waves: 'Órbitas' }
const { googlePending, googleCredential, cancelGoogle } = useGoogleAccess(c)
onMounted(() => {
  if (page.value === 'account') void refreshDevices()
  if (page.value === 'backup' && me.value.mode === 'advanced' && !existingCode.value) prepareCode()
})
onBeforeUnmount(() => { mounted = false; password.value = ''; generated.value = ''; code.value = '' })
async function refreshDevices() {
  try { devices.value = await c.request<DeviceItem[]>('devices') } catch (e) { s.error = errorMessage(e) }
}
async function update(data: object) {
  const next = await c.request<SelfProfile>('profile/update', { version: draft.version, ...data }).catch(e => {
    if (e instanceof SocialError && (e.code === 'conflict' || e.code === 'review')) stale.value = true
    throw e
  })
  await c.refresh(next)
  if ('anthem' in data && (draft.anthem?.videoId !== next.anthem?.videoId || (draft.anthem?.start ?? 0) !== (next.anthem?.start ?? 0))) {
    draft.version = next.version
    throw new Error('El servicio aún no admite este fragmento. Los demás cambios se guardaron.')
  }
  s.notice = 'Cambios guardados.'
  emit('saved')
}
function edit() {
  void c.run(() => update({ handle: draft.handle, name: draft.name, bio: draft.bio, mood: draft.mood, anthem: draft.anthem ?? null }))
}
function privacy() {
  void c.run(async () => {
    if (draft.visibility === 'public' && me.value.visibility === 'private' && page.value !== 'review') {
      requests.value = await c.group('incoming')
      decisions.value = {}
      const lists: typeof rules.value = {}
      for (const p of me.value.lists || []) {
        if (p.rule) lists[p.id] = { version: p.version, name: p.name, rule: { ...p.rule, selected: [...p.rule.selected] } }
      }
      rules.value = lists
      page.value = 'review'
      return
    }
    await update({ visibility: draft.visibility, privacy: draft.privacy, search: draft.search, discover: draft.discover,
      home: draft.home, reviewed: page.value === 'review', requests: decisions.value, lists: rules.value })
  })
}
function menu(kind: MediaKind) {
  if (s.busy || editingMedia.value) return
  picked.value = kind
  mediaError.value = ''
  dialog.value = 'menu'
}
function pick(kind: MediaKind) {
  dialog.value = undefined
  if (c.host.pick) c.host.pick(kind)
  else (kind === 'avatar' ? avatarInput.value : bannerInput.value)?.click()
}
function fileChanged(event: Event, kind: MediaKind) {
  const input = event.target as HTMLInputElement
  const file = input.files?.[0]
  input.value = ''
  if (!file || editingMedia.value) return
  try { validateMedia(file) }
  catch (e) { s.error = errorMessage(e); return }
  s.error = s.notice = mediaError.value = ''
  picked.value = kind
  selected.value = file
}
async function media(crop?: Crop) {
  if (editingMedia.value || !me.value) return
  mediaError.value = ''
  const kind = picked.value
  const owner = me.value.id
  const session = c.transport.auth
  const current = () => mounted && me.value?.id === owner && c.transport.auth === session
  editingMedia.value = true
  let updated: SelfProfile | undefined
  try {
    if (!crop) {
      updated = (await c.request<{ me?: SelfProfile }>('media/remove', { kind, withMe: true })).me
      if (current()) s.notice = kind === 'avatar' ? 'Se quitó la foto de perfil.' : 'Se quitó el banner.'
    } else {
      if (!selected.value) return
      const encoded = await encodeFile(selected.value, kind, crop)
      if (!current()) return
      const result = await c.request<{id: string, pending: boolean, me?: SelfProfile}>('media/upload', { ...encoded, withMe: true })
      if (!current()) return
      updated = result.me
      // Cache the file before the new profile asks for it.
      if (!result.pending) await rememberUpload(c, owner, { ...encoded, id: result.id })
      s.notice = result.pending ? 'Archivo enviado a revisión. Mientras tanto se mantiene la versión anterior.' : 'Perfil actualizado.'
    }
    if (!current()) return
    selected.value = undefined
    dialog.value = undefined
    await c.refresh(updated)
    if (!current()) return
    draft.version = me.value.version
    draft.avatar = me.value.avatar
    draft.banner = me.value.banner
  } catch (e) {
    if (selected.value || dialog.value) mediaError.value = errorMessage(e)
    else s.error = errorMessage(e)
  } finally { editingMedia.value = false }
}
function prepareCode() { generated.value = recoveryCode(); saved.value = false }
async function identity(google: boolean) {
  if (google) return googleCredential()
  return c.transport.email(s.config!, email.value, password.value, 'login')
}
function exportBeforeRemoval() {
  void c.run(async () => {
    verifiedExport.value = false
    exported.value = undefined
    await c.synchronize({ force: true })
    await c.refresh()
    if (s.locked || s.sync || s.conflicts.length) throw new Error('Desbloquea y sincroniza tu biblioteca antes de exportarla.')
    const revision = me.value.libraryRev
    await c.host.exportFile(s.cloud)
    exported.value = revision
  })
}
function confirmAccess(google = false, link = false) {
  void c.run(async () => {
    const credentials = await identity(google)
    password.value = ''
    if (page.value === 'delete') {
      if (!canDelete.value) throw new Error('Revisa tus opciones antes de borrar la cuenta.')
      if (choice.value !== 'delete') {
        await c.refresh()
        if (s.locked || s.sync || s.conflicts.length || c.backup.rev !== me.value.libraryRev || !canDelete.value)
          throw new Error('Tu copia cambió. Sincronízala y comprueba que tienes la última versión antes de continuar.')
        if (choice.value === 'keep') await c.host.save(s.cloud)
      }
      const result = await c.request<{pendingIdentities?: number}>('delete', { ...credentials, confirm: confirmation.value,
        ...(choice.value !== 'delete' && { libraryRev: c.backup.rev }) })
      await c.forget()
      emit('signout')
      s.notice = result.pendingIdentities ? 'Perfil y biblioteca eliminados. Vuelve a entrar con cada acceso pendiente para completar su baja.' : 'Se ha eliminado tu cuenta de Openfy.'
      return
    }
    try {
      await c.request(link ? 'link' : 'reauth', credentials)
      if (link || me.value.googleLinked === undefined && s.config?.google) await c.refresh()
    }
    catch (e) {
      if (link && e instanceof SocialError && e.code === 'reauth') requiresAuth.value = true
      throw e
    }
    requiresAuth.value = false
    s.notice = link ? 'Acceso vinculado.' : 'Identidad confirmada. Ya puedes aplicar el cambio.'
  })
}
function setMode(mode: Protection) {
  newMode.value = mode
  if (mode === 'advanced') prepareCode()
  else generated.value = ''
}
function sync() {
  void c.run(async () => {
    const key = generated.value || code.value
    if (generated.value && !saved.value) throw new Error('Guarda tu código antes de continuar.')
    if (s.locked && !validRecovery(key)) throw new Error('Escribe tu código completo.')
    try { await c.synchronize({ force: true, mode: newMode.value, code: key || undefined,
      resolve: s.conflicts.length ? choices.value : undefined }) }
    catch (e) { if ((e as {code?: string}).code === 'reauth') requiresAuth.value = true; throw e }
    await c.refresh()
    choices.value = {}
    generated.value = code.value = ''
    newMode.value = undefined
    showKey.value = false
    if (!s.sync) s.notice = 'Biblioteca sincronizada.'
  })
}
function manage(id: string, revoke: boolean) {
  void c.run(async () => {
    await c.mutate(revoke ? 'device/revoke' : 'device/activity', { id, enabled: !devices.value.find(x => x.id === id)?.enabled })
    await refreshDevices()
    if (!revoke) await c.pulse(true)
  })
}
function unblock(id: string) {
  void c.run(async () => {
    await c.mutate('relationship', { change: 'unblock', id }, randomId())
    draft.version = me.value.version
  })
}
function back() {
  if (page.value === 'review') page.value = 'privacy'
  else if (page.value === 'delete') {
    confirmation.value = password.value = ''
    exported.value = undefined
    verifiedExport.value = false
    page.value = 'account'
  }
  else emit('back')
}
</script>

<template>
  <div v-if="me" class="of-form">
    <button class="of-link" @click="back"><ArrowLeft :size="17"/> Volver</button>
    <h2>{{ titles[page] }}</h2>
    <button v-if="googlePending" class="of-link" @click="cancelGoogle">Cancelar acceso con Google</button>
    <div v-if="stale" class="of-note of-stack">
      <p>Hay una versión más reciente. Si actualizas, se descartarán los cambios sin guardar de esta pantalla.</p>
      <button class="of-outline" @click="c.run(reloadDraft)">Cargar la versión actual</button>
    </div>
    <template v-if="page === 'edit'">
      <div class="of-editor">
        <Portrait :client="c" :owner="me.id" :name="draft.name" :media="draft.banner" :mood="draft.mood" banner />
        <button class="of-icon of-edit-banner" aria-label="Cambiar banner" aria-haspopup="dialog" @click="menu('banner')"><Camera :size="18"/></button>
        <button class="of-edit-avatar" aria-label="Cambiar foto de perfil" aria-haspopup="dialog" @click="menu('avatar')">
          <Portrait :client="c" :owner="me.id" :name="draft.name" :media="draft.avatar" :mood="draft.mood"/><Camera :size="18"/>
        </button>
      </div>
      <input ref="avatarInput" hidden type="file" accept="image/*" @change="fileChanged($event, 'avatar')">
      <input ref="bannerInput" hidden type="file" accept="image/*,video/*" @change="fileChanged($event, 'banner')">
      <SocialDialog v-if="dialog" :title="picked === 'avatar' ? 'Foto de perfil' : 'Banner'" :size="dialog === 'view' ? 'wide' : undefined"
        :locked="editingMedia" @close="dialog = undefined">
        <div v-if="dialog === 'menu'" class="of-photo-menu">
          <button class="of-line" :disabled="!draft[picked]" @click="dialog = 'view'"><Eye :size="20"/> Ver {{ selectedName }}</button>
          <button class="of-line" @click="pick(picked)"><ImagePlus :size="20"/> Elegir {{ selectedName }}</button>
          <button class="of-line of-danger" :disabled="!canRemove" @click="dialog = 'remove'"><Trash2 :size="20"/> Quitar {{ selectedName }}</button>
          <p v-if="picked === 'banner'" class="of-hint">Foto, GIF o vídeo de hasta 65 MB. Los clips se recortan a seis segundos sin sonido.</p>
        </div>
        <div v-else-if="dialog === 'view'" class="of-media-view">
          <Portrait :client="c" :owner="me.id" :name="draft.name" :media="draft[picked]" :banner="picked === 'banner'"/>
        </div>
        <div v-else class="of-stack">
          <p>¿Quieres quitar {{ picked === 'avatar' ? 'tu foto de perfil' : 'tu banner' }}? También se descartará cualquier versión pendiente de revisión.</p>
          <p v-if="mediaError" role="alert" class="of-danger">{{ mediaError }}</p>
          <div class="of-actions">
            <button class="of-chip" :disabled="editingMedia" @click="dialog = undefined">Cancelar</button>
            <button class="of-outline of-danger" :disabled="editingMedia" @click="media()">Quitar {{ selectedName }}</button>
          </div>
        </div>
      </SocialDialog>
      <MediaCropper v-if="selected" :file="selected" :kind="picked" :pending="editingMedia" :error="mediaError" :moderator="me.moderator"
        @cancel="selected = undefined" @confirm="media"/>
      <p v-if="me.pendingMedia.length" class="of-note">Hay contenido pendiente de revisión.</p>
      <form class="of-stack" @submit.prevent="edit">
        <label>Nombre visible<input v-model="draft.name" maxlength="48" required></label>
        <label>Nombre de usuario<input v-model="draft.handle" maxlength="24" pattern="[A-Za-z0-9_]{3,24}" required></label>
        <label>Biografía<textarea v-model="draft.bio" maxlength="240" rows="3" placeholder="Lo que te mueve…"/></label>
        <ProfileSong :client="c" :song="draft.anthem" @select="draft.anthem = $event"/>
        <template v-if="draft.mood && !draft.banner">
          <h3>Fondo del perfil</h3>
          <label class="of-line">Color del perfil<input v-model="draft.mood.color" type="color"></label>
          <label class="of-line">Efecto<select v-model="draft.mood.effect"><option v-for="(name, key) in effects" :key="key" :value="key">{{ name }}</option></select></label>
          <label v-if="draft.mood.effect !== 'still'" class="of-line">Velocidad<input v-model.number="draft.mood.speed" type="range" min="0.25" max="3" step=".25"></label>
          <label v-if="draft.mood.effect !== 'still'" class="of-line">Intensidad<input v-model.number="draft.mood.intensity" type="range" min="0" max="100"></label>
        </template>
        <button class="of-primary" :disabled="s.busy"><Check :size="18" /> Guardar perfil</button>
      </form>
    </template>
    <template v-else-if="page === 'privacy' || page === 'review'">
      <p v-if="page === 'review' && draft.anthem" class="of-note">Tu canción «{{ draft.anthem.title }}» también aparecerá en el perfil público.</p>
      <template v-if="page === 'privacy'">
        <div class="of-choice">
          <button :aria-pressed="draft.visibility === 'private'" @click="draft.visibility = 'private'"><LockKeyhole :size="16"/> Privada</button>
          <button :aria-pressed="draft.visibility === 'public'" @click="draft.visibility = 'public'"><Globe :size="16"/> Pública</button>
        </div>
        <p class="of-hint">{{ draft.visibility === 'private' ? 'Solo tus seguidores aprobados verán música. Conservas a tus seguidores actuales.' : 'Tu perfil se podrá visitar sin iniciar sesión. Un bloqueo no identifica a quien vuelve como invitado.' }}</p>
        <template v-if="draft.visibility === 'private' && me.followers.length">
          <button class="of-link" :aria-expanded="reviewingFollowers" @click="c.run(reviewFollowers)">{{ reviewingFollowers ? 'Ocultar seguidores' : 'Revisar seguidores' }}</button>
          <template v-if="reviewingFollowers">
            <p class="of-hint">Retirar a alguien se aplica en el momento, incluso si sales sin guardar los demás cambios.</p>
            <div v-for="follower of followers" :key="follower.id" class="of-line">
              <span>@{{ follower.handle }}</span>
              <button class="of-chip" :disabled="s.busy" @click="c.run(() => removeFollower(follower))">Retirar</button>
            </div>
          </template>
        </template>
        <label class="of-line">Aparecer en búsquedas<select v-model="draft.search"><option value="name">Nombre y @usuario</option><option value="exact">Solo @usuario exacto</option><option value="hidden">Oculto</option></select></label>
        <label class="of-toggle"><input v-model="draft.discover" type="checkbox"> Permitir «Conectar cerca» al abrirlo</label>
        <label class="of-toggle"><input v-model="draft.home" type="checkbox"> Mostrar a mis amigos en Inicio</label>
      </template>
      <p v-else class="of-note">Comprueba qué quedará visible. Elige qué hacer con cada solicitud antes de confirmar.</p>
      <h3>Quién puede ver tu música</h3>
      <AudiencePicker v-for="signal in signals" :key="signal" v-model="draft.privacy[signal]" :client="c" :label="signalsLabels[signal]" @identified="identify"/>
      <p class="of-hint">La sesión privada oculta las tres señales en todos tus dispositivos<span class="of-wide"> y en Discord</span>. El historial permanece en tu equipo.</p>
      <PermissionPreview :me="me" :visibility="draft.visibility" :names="names" :privacy="draft.privacy" :private-session="s.pending || s.privateUntil > s.now"/>
      <template v-if="page === 'review'">
        <h3>Listas compartidas</h3>
        <p v-if="!Object.keys(rules).length">No hay listas compartidas.</p>
        <div v-for="(item, id) in rules" :key="id">
          <AudiencePicker v-model="item.rule" :client="c" :label="item.name" playlist @identified="identify"/>
          <label class="of-toggle"><input v-model="item.rule.listed" type="checkbox"> Mostrar en el perfil</label>
          <label class="of-toggle"><input v-model="item.rule.follow" type="checkbox"> Permitir que la sigan</label>
          <label class="of-line">Quién puede copiar<select v-model="item.rule.copy"><option value="readers">Todos con acceso</option><option value="members">Con cuenta y acceso</option><option value="none">Nadie</option></select></label>
          <PermissionPreview :me="me" :names="names" :visibility="draft.visibility" :rule="item.rule"/>
        </div>
        <h3>Solicitudes pendientes</h3>
        <p v-if="!requests.length">No hay solicitudes pendientes.</p>
        <label v-for="p in requests" :key="p.id" class="of-line">
          <span>@{{ p.handle }} {{ p.rel.follower ? '· Tendrás una nueva amistad si aceptas' : '' }}</span>
          <select v-model="decisions[p.id]"><option disabled :value="undefined">Decidir</option><option value="accept">Aceptar</option><option value="reject">Descartar</option><option value="block">Bloquear</option></select>
        </label>
      </template>
      <button class="of-primary" :disabled="s.busy || stale || page === 'review' && requests.some(p => !decisions[p.id])" @click="privacy">{{ page === 'review' ? 'Confirmar cuenta pública' : draft.visibility === 'public' && me.visibility === 'private' ? 'Revisar antes de abrir' : 'Guardar privacidad' }}</button>
      <template v-if="page === 'privacy' && me.blocked.length">
        <h3>Personas bloqueadas</h3>
        <div v-for="person in me.blocked" :key="person.id" class="of-line">@{{ person.handle }}<button class="of-chip" @click="unblock(person.id)">Desbloquear</button></div>
      </template>
    </template>
    <template v-else-if="page === 'backup'">
      <p>Sincroniza los favoritos, álbumes y listas del catálogo. El audio, los archivos importados y el historial permanecen en el dispositivo.</p>
      <div v-if="s.otherLibrary && !s.locked" class="of-note of-stack">
        <p>La biblioteca de este dispositivo está vinculada a otra cuenta. Tu música se mantiene separada.</p>
        <label class="of-toggle"><input v-model="confirmCombine" type="checkbox"> Tengo permiso para añadir esta biblioteca a mi cuenta y sincronizar aquí los próximos cambios.</label>
        <button class="of-outline" :disabled="!confirmCombine || s.busy" @click="c.run(() => c.synchronize({ combine: true, force: true }))">Combinar bibliotecas</button>
      </div>
      <div class="of-note"><ShieldCheck :size="20"/> {{ me.mode === 'advanced' ? 'Cifrado de extremo a extremo' : 'Recuperación automática' }} · {{ s.locked ? 'Bloqueada' : 'Versión ' + me.libraryRev }}</div>
      <template v-if="s.locked && existingCode">
        <label>Código de recuperación<input v-model.trim="code" type="password" autocomplete="off" placeholder="Código de otro dispositivo"></label>
        <p class="of-hint">En otro equipo autorizado, abre Biblioteca privada y pulsa «Mostrar código». Recuperar la contraseña no abre esta copia.</p>
      </template>
      <template v-if="generated">
        <p>Guarda este código fuera de Openfy. Si pierdes todos los equipos autorizados y el código, la copia privada quedará inaccesible.</p>
        <code class="of-code">{{ generated }}</code>
        <label class="of-toggle"><input v-model="saved" type="checkbox"> Guardé el código en un lugar seguro</label>
      </template>
      <template v-else-if="!s.locked && !newMode && !s.conflicts.length">
        <p>{{ s.cloud.favorites.length }} {{ s.cloud.favorites.length === 1 ? 'favorito' : 'favoritos' }} · {{ s.cloud.savedAlbums.length }} {{ s.cloud.savedAlbums.length === 1 ? 'álbum' : 'álbumes' }} · {{ s.cloud.playlists.length }} {{ s.cloud.playlists.length === 1 ? 'lista privada' : 'listas privadas' }}</p>
        <button v-if="me.mode === 'advanced'" class="of-link" @click="showKey = !showKey"><EyeOff v-if="showKey" :size="17"/><Eye v-else :size="17"/> {{ showKey ? 'Ocultar código' : 'Mostrar código' }}</button>
        <code v-if="showKey" class="of-code">{{ c.backup.code }}</code>
        <button class="of-line" @click="setMode(me.mode === 'advanced' ? 'automatic' : 'advanced')">{{ me.mode === 'advanced' ? 'Volver a recuperación automática' : 'Activar cifrado de extremo a extremo' }} <ChevronRight :size="18"/></button>
        <button class="of-link" @click="c.run(() => c.host.exportFile(s.cloud))"><ArrowDownToLine :size="17" /> Exportar copia sin cifrar</button>
      </template>
      <p v-if="newMode === 'automatic'" class="of-note">Al confirmar, el servicio podrá procesar los metadatos de tu biblioteca privada. Solo tú podrás abrirla en Openfy.</p>
      <p v-if="newMode === 'advanced'" class="of-hint">La copia nueva se verificará antes de sustituir la anterior. El proveedor puede conservar respaldos históricos durante siete días.</p>
      <p v-if="s.sync" role="status" class="of-hint">{{ s.sync }}</p>
      <div v-for="item in s.conflicts" :key="item.key" class="of-stack of-note">
        <h3>{{ item.local?.name || item.remote?.name }}</h3>
        <p>En este equipo · {{ item.local ? item.local.name + ' (' + item.local.trackIds.length + ')' : 'Eliminada' }}</p>
        <p>En tu cuenta · {{ item.remote ? item.remote.name + ' (' + item.remote.trackIds.length + ')' : 'Eliminada' }}</p>
        <label>Versión para la biblioteca privada
          <select v-model="choices[item.key]" required>
            <option disabled :value="undefined">Selecciona una opción</option>
            <option v-if="item.local && item.remote" value="both">Conservar ambas por separado</option>
            <option value="remote">{{ item.remote ? 'Usar la de mi cuenta' : 'Mantener la eliminación de mi cuenta' }}</option>
            <option value="local">{{ item.local ? 'Usar la de este equipo' : 'Eliminar también la de mi cuenta' }}</option>
          </select>
        </label>
      </div>
      <div class="of-actions">
        <button class="of-primary" :disabled="s.busy || !!generated && !saved || undecided" @click="sync">{{ s.conflicts.length ? 'Aplicar a mi biblioteca privada' : newMode || generated ? 'Confirmar protección' : s.locked ? 'Desbloquear' : 'Sincronizar ahora' }}</button>
        <button v-if="newMode" class="of-link" @click="generated = ''; newMode = undefined">Cancelar</button>
      </div>
    </template>
    <template v-else-if="page === 'account'">
      <h3>Sesiones abiertas</h3>
      <p class="of-hint">Cerrar una sesión de Openfy conserva la sincronización local por Wi-Fi con el PC.</p>
      <div v-for="d in devices" :key="d.id" class="of-stack" role="group" :aria-label="d.name">
        <div><strong>{{ d.name }} {{ d.id === me.device ? '· Este equipo' : '' }}</strong>
          <p class="of-hint">Inicio de sesión · {{ new Date(d.created).toLocaleString('es-MX', { dateStyle: 'medium', timeStyle: 'short' }) }}</p>
        </div>
        <label class="of-toggle"><input type="checkbox" :checked="d.enabled" :disabled="s.busy" @change="manage(d.id, false)">Compartir actividad</label>
        <button v-if="d.id !== me.device" class="of-link" :disabled="s.busy" @click="manage(d.id, true)">Cerrar sesión en este dispositivo</button>
      </div>
      <div v-if="s.config?.google && me.googleLinked" class="of-line">Google vinculado <Check class="of-success" :size="19"/></div>
      <button v-else-if="s.config?.google && me.googleLinked === false" class="of-line" :disabled="s.busy || requiresAuth" @click="confirmAccess(true, true)">Vincular Google <ChevronRight :size="18"/></button>
      <button class="of-outline of-signout" :disabled="s.busy" @click="leaving = true"><LogOut :size="18"/> Cerrar sesión</button>
      <SignOutDialog v-if="leaving" :client="c" @close="leaving = false"/>
      <button class="of-line of-danger" :disabled="s.busy" @click="page = 'delete'">Eliminar cuenta <Trash2 :size="18"/></button>
    </template>
    <template v-else-if="page === 'delete'">
      <p class="of-note"><ShieldAlert :size="20"/> Se eliminarán el perfil, el respaldo, tus relaciones y tus publicaciones. Los archivos musicales originales y las copias ya autorizadas de otras personas no se borrarán.</p>
      <label>En este dispositivo<select v-model="choice" aria-label="En este dispositivo"><option value="keep">Conservar una copia como invitado</option><option value="export">Exportar antes de borrar</option><option value="delete">Eliminar sin conservar el respaldo</option></select></label>
      <template v-if="choice === 'export'">
        <button type="button" class="of-outline" :disabled="s.busy" @click="exportBeforeRemoval"><ArrowDownToLine :size="16"/> Exportar biblioteca</button>
        <p class="of-hint">El archivo contiene los metadatos de tu biblioteca sin cifrar. Guárdalo en un lugar privado.</p>
        <label v-if="exported === me.libraryRev" class="of-toggle"><input v-model="verifiedExport" type="checkbox"> Comprobé que se guardó el archivo</label>
      </template>
      <label>Escribe {{ me.handle }} para confirmar<input v-model="confirmation" autocomplete="off"></label>
    </template>
    <form v-if="requiresAuth || page === 'delete'" class="of-stack" @submit.prevent="confirmAccess()">
      <h3>Confirma tu identidad</h3>
      <label>Correo<input v-model.trim="email" type="email" required autocomplete="email"></label>
      <label>Contraseña<input v-model="password" type="password" required autocomplete="current-password"></label>
      <button :class="page === 'delete' ? 'of-danger of-outline' : 'of-primary'" :disabled="s.busy || page === 'delete' && !canDelete">{{ page === 'delete' ? 'Eliminar definitivamente' : 'Verificar' }}</button>
      <button v-if="s.config?.google" type="button" class="of-chip" :disabled="s.busy || page === 'delete' && !canDelete" @click="confirmAccess(true)">{{ page === 'delete' ? 'Confirmar eliminación con Google' : 'Confirmar con Google' }}</button>
    </form>
  </div>
</template>
