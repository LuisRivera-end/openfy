<script setup lang="ts">
import { onBeforeUnmount, ref, computed } from 'vue'
import { ArrowRight, LockKeyhole, Globe, ArrowLeft, Mail, Server } from '@lucide/vue'
import type { SocialController } from './controller'
import { SocialError, type Credential } from './transport'
import { useGoogleAccess } from './google'
const props = defineProps<{ client: SocialController, setup?: boolean }>()
const emit = defineEmits<{ done: [], back: [] }>()
const c = props.client, s = c.state
const address = ref(s.origin)
const server = ref(props.setup || !s.config)
const action = ref<'login'|'register'|'reset'|'verify'>('login')
const profile = ref(false)
const email = ref('')
const password = ref('')
const handle = ref('')
const name = ref('')
const visibility = ref<'private'|'public'>('private')
const mode = ref<'advanced'|'automatic'>('automatic')
const accepted = ref(false)
const { googlePending, googleCredential, cancelGoogle } = useGoogleAccess(c)
const removal = ref(false)
let identity: Credential | undefined
const creating = computed(() => profile.value || action.value === 'register' && s.config?.local === true)
const title = computed(() => server.value ? 'Servicio de Openfy' : profile.value ? 'Crea tu perfil' :
  ({ login: 'Inicia sesión', register: 'Crea una cuenta', reset: 'Recupera tu cuenta', verify: 'Confirma tu correo' })[action.value])
function configure() {
  void c.run(async () => { await c.configure(address.value); server.value = false })
}
async function finish(credentials: Credential) {
  let signedIn: boolean
  try {
    signedIn = await c.signIn({ ...credentials,
      ...(creating.value && { handle: handle.value, name: name.value, visibility: visibility.value, mode: mode.value, terms: accepted.value }),
      register: action.value === 'register' && s.config?.local === true })
  } catch (error) {
    if (error instanceof SocialError && error.code === 'deleting') {
      identity = credentials
      password.value = ''
      removal.value = true
    }
    throw error
  }
  if (signedIn) { password.value = ''; identity = undefined; emit('done') }
  else { identity = credentials; profile.value = true }
}
function completeRemoval() {
  void c.run(async () => {
    const result = await c.request<{pendingIdentities: number}>('identity/cleanup', { ...identity, confirm: true })
    removal.value = false
    identity = undefined
    s.notice = result.pendingIdentities ? 'La baja sigue pendiente. Vuelve a acceder para reintentarlo.' : 'Se eliminó el acceso de Openfy.'
  })
}
function submit() {
  void c.run(async () => {
    if (!s.config) return
    if (creating.value && !accepted.value) throw new Error('Lee y acepta las normas para crear tu perfil.')
    if (profile.value && identity) return finish(identity)
    const credentials = await c.transport.email(s.config, email.value.trim(), password.value, action.value)
    if (action.value === 'reset' || action.value === 'verify' || action.value === 'register' && !s.config.local) {
      s.notice = action.value === 'reset' ? 'Revisa tu correo para recuperar el acceso.' : 'Confirma el enlace del correo. Después, inicia sesión para terminar tu perfil.'
      action.value = 'login'
      password.value = ''
      return
    }
    await finish(credentials)
  })
}
function google() {
  void c.run(async () => finish(await googleCredential()))
}
onBeforeUnmount(() => { identity = undefined; password.value = '' })
</script>
<template>
  <div class="of-form of-login">
    <button class="of-link" :disabled="s.busy" @click="emit('back')"><ArrowLeft :size="17" /> Amigos</button>
    <h2>{{ title }}</h2>
    <form v-if="server" class="of-stack" @submit.prevent="configure">
      <p>Conecta la dirección que te dio el administrador de Openfy. El reproductor y tus archivos siguen disponibles sin cuenta.</p>
      <label>Dirección del servicio<input v-model.trim="address" required type="url" placeholder="https://…" autocomplete="off" /></label>
      <p class="of-hint">Usa solo un servidor de confianza. Gestionará el perfil y la copia del catálogo que decidas guardar.</p>
      <button class="of-primary" :disabled="s.busy">Conectar <ArrowRight :size="17" /></button>
    </form>
    <div v-else-if="removal" class="of-stack">
      <p>Confirma que quieres eliminar esta credencial de Openfy. Tu cuenta personal de Google se conservará.</p>
      <button class="of-primary" :disabled="s.busy" @click="completeRemoval">Completar baja del acceso</button>
      <button class="of-link" :disabled="s.busy" @click="emit('back')">Cancelar</button>
    </div>
    <template v-else-if="s.config">
      <p v-if="s.config.local" class="of-note">Entorno local de pruebas. Usa datos ficticios.</p>
      <button v-if="s.config.google && !profile && action === 'login'" class="of-outline of-wide" :disabled="s.busy" @click="google">Continuar con Google</button>
      <button v-if="googlePending" class="of-link" @click="cancelGoogle">Cancelar acceso con Google</button>
      <form class="of-stack" @submit.prevent="submit">
        <template v-if="!profile">
          <label>Correo electrónico<input v-model="email" placeholder="tu@correo.com" type="email" required autocomplete="email"></label>
          <label v-if="action !== 'reset'">Contraseña<input v-model="password" minlength="8" maxlength="256" type="password" required :autocomplete="action === 'register' ? 'new-password' : 'current-password'"></label>
          <p v-if="action === 'register' && !s.config.local" class="of-hint">Te enviaremos un enlace de verificación. Después podrás crear tu perfil y elegir cómo proteger tu biblioteca.</p>
        </template>
        <template v-if="creating">
          <label>Nombre de usuario<input v-model="handle" required pattern="[a-zA-Z0-9_]{3,24}" placeholder="usuario" maxlength="24" autocomplete="username"></label>
          <label>Nombre visible<input v-model="name" maxlength="48" placeholder="Cómo te verán tus amigos"></label>
          <div class="of-choice">
            <button type="button" :aria-pressed="visibility === 'private'" @click="visibility = 'private'"><LockKeyhole :size="16"/> Privada</button>
            <button type="button" :aria-pressed="visibility === 'public'" @click="visibility = 'public'"><Globe :size="16"/> Pública</button>
          </div>
          <p class="of-hint">{{ visibility === 'private' ? 'Tú apruebas cada solicitud. Tu foto, biografía y contadores siguen visibles.' : 'También podrán visitar tu perfil quienes usen Openfy sin cuenta.' }}</p>
          <label>Protección de la biblioteca<select v-model="mode"><option value="automatic">Recuperación automática</option><option value="advanced">Cifrado de extremo a extremo</option></select></label>
          <p class="of-hint">{{ mode === 'advanced' ? 'Guardarás un código antes de subir tu primera copia. Sin él ni otro equipo autorizado, no podrás recuperarla.' : 'Se combinarán tus favoritos, álbumes y listas del catálogo. El servicio podrá procesar esos datos. Tus archivos e historial se quedan aquí.' }}</p>
          <details><summary>Normas de la comunidad</summary><p>Respeta a los demás. No publiques acoso, amenazas, suplantaciones, datos ajenos ni contenido ilegal o sexual explícito. Sube solo material que tengas derecho a usar. Puedes denunciar o bloquear desde cada perfil. El propietario de Openfy revisa las denuncias y puede retirar publicaciones o suspender cuentas.</p></details>
          <label class="of-toggle"><input v-model="accepted" type="checkbox" required> Acepto las normas de la comunidad</label>
        </template>
        <button class="of-primary" :disabled="s.busy">{{ creating ? 'Crear perfil' : action === 'login' ? 'Entrar en Openfy' : action === 'register' ? 'Enviar verificación' : 'Enviar correo' }}<ArrowRight :size="17"/></button>
      </form>
      <div v-if="!profile" class="of-stack">
        <button class="of-link" :disabled="s.busy" @click="action = action === 'login' ? 'register' : 'login'">{{ action === 'login' ? 'Crear cuenta de Openfy' : 'Volver al inicio de sesión' }}</button>
        <div v-if="!s.config.local && action === 'login'" class="of-actions">
          <button class="of-link" :disabled="s.busy" @click="action = 'reset'">Olvidé mi contraseña</button>
          <button class="of-link" :disabled="s.busy" @click="action = 'verify'"><Mail :size="15"/> Reenviar verificación</button>
        </div>
      </div>
      <button class="of-link of-hint" :disabled="s.busy" @click="server = true"><Server :size="15" />{{ s.origin }}</button>
    </template>
  </div>
</template>
