import { computed, ref, watch } from 'vue'
import type { SocialController } from '../../client/controller'
import { SocialError, type Credential } from '../../client/transport'
import { button, field, select, text, toggle, type Form, type Node } from './model'

export interface FormContext {
  client: SocialController
  go(command: string, value?: string): unknown
  external(url: string): void
  /** Opens the picker of the system. The app answers with the event 'picked'. */
  pick?(kind: 'avatar'|'banner'): void
  /** Rejects when the system did not accept the text. */
  copy?(text: string): Promise<unknown>
  /** Opens the share sheet of the system. Windows has no button for it. */
  share?(text: string, title: string): Promise<unknown>
  /** The identifier in the address of the form, such as a playlist. */
  list?: string
}
export const rules = 'Respeta a los demás. No publiques acoso, amenazas, suplantaciones, datos ajenos ni contenido ilegal o sexual explícito. Sube solo material que tengas derecho a usar. Puedes denunciar o bloquear desde cada perfil. El propietario de Openfy revisa las denuncias y puede retirar publicaciones o suspender cuentas.'

/** The command that opens a form still holds the controller, which drops anything else it is asked to run meanwhile. */
export function whenIdle(client: SocialController, fn: () => unknown) {
  if (!client.state.busy) { void fn(); return }
  const stop = watch(() => client.state.busy, busy => { if (!busy) { stop(); void fn() } }, { flush: 'sync' })
}

/** Google consents in the system browser. The app only waits for the isolated result. */
export function googleAccess({ client, external }: FormContext) {
  const pending = ref(false)
  let cancelled = false
  return {
    pending,
    cancel() { cancelled = true },
    async credential() {
      cancelled = false
      pending.value = true
      try { return await client.transport.google(external, () => cancelled) }
      finally { pending.value = false }
    },
  }
}

/** Twin of AuthPanel.vue, which remains the form of the web app. */
export function accessForm(ctx: FormContext): Form {
  const c = ctx.client, s = c.state
  const action = ref<'login'|'register'|'reset'|'verify'>('login')
  const profile = ref(false), removal = ref(false), accepted = ref(false)
  const email = ref(''), password = ref(''), handle = ref(''), name = ref('')
  const visibility = ref<'private'|'public'>('private')
  const mode = ref<'advanced'|'automatic'>('automatic')
  const google = googleAccess(ctx)
  let identity: Credential | undefined, closed = false
  const creating = computed(() => profile.value || action.value === 'register' && s.config?.local === true)
  function connect() { if (!s.config) return c.run(() => c.connect()) }
  async function finish(credentials: Credential) {
    let signedIn: boolean
    try {
      signedIn = await c.signIn({ ...credentials,
        ...(creating.value && { handle: handle.value, name: name.value, visibility: visibility.value, mode: mode.value, terms: accepted.value }),
        register: action.value === 'register' && s.config?.local === true })
    } catch (error) {
      if (error instanceof SocialError && error.code === 'deleting' && !closed) {
        identity = credentials
        password.value = ''
        removal.value = true
      }
      throw error
    }
    if (closed) return
    if (signedIn) { password.value = ''; identity = undefined; ctx.go(s.locked ? 'backup' : 'mine') }
    else { identity = credentials; profile.value = true }
  }
  function completeRemoval() {
    return c.run(async () => {
      const result = await c.request<{ pendingIdentities: number }>('identity/cleanup', { ...identity, confirm: true })
      removal.value = false
      identity = undefined
      s.notice = result.pendingIdentities ? 'La baja sigue pendiente. Vuelve a acceder para reintentarlo.' : 'Se eliminó el acceso de Openfy.'
    })
  }
  function validate() {
    if (!profile.value) {
      if (!/^\S+@\S+$/.test(email.value.trim())) throw new Error('Escribe un correo electrónico válido.')
      if (action.value !== 'reset' && password.value.length < 8) throw new Error('La contraseña necesita al menos ocho caracteres.')
    }
    if (!creating.value) return
    if (!/^[a-zA-Z0-9_]{3,24}$/.test(handle.value)) throw new Error('El nombre de usuario admite de 3 a 24 letras, números o guiones bajos.')
    if (!accepted.value) throw new Error('Lee y acepta las normas para crear tu perfil.')
  }
  function submit() {
    return c.run(async () => {
      if (!s.config) return
      validate()
      if (profile.value && identity) return finish(identity)
      const credentials = await c.transport.email(s.config, email.value.trim(), password.value, action.value)
      if (closed) return
      if (action.value === 'reset' || action.value === 'verify' || action.value === 'register' && !s.config.local) {
        s.notice = action.value === 'reset' ? 'Revisa tu correo para recuperar el acceso.' : 'Confirma el enlace del correo. Después, inicia sesión para terminar tu perfil.'
        action.value = 'login'
        password.value = ''
        return
      }
      await finish(credentials)
    })
  }
  const titles = { login: 'Inicia sesión', register: 'Crea una cuenta', reset: 'Recupera tu cuenta', verify: 'Confirma tu correo' }
  function nodes(): Node[] {
    const disabled = s.busy
    if (!s.config) return [
      text('state', disabled ? 'Preparando el acceso…' : 'No pudimos abrir Amigos. Tu música sigue disponible en este dispositivo.', 'body', { live: true }),
      ...(disabled ? [] : [button('connect', 'Reintentar', connect, { tone: 'primary', icon: 'retry' })]),
    ]
    if (removal.value) return [
      text('removal', 'Confirma que quieres eliminar esta credencial de Openfy. Tu cuenta personal de Google se conservará.'),
      button('remove', 'Completar baja del acceso', completeRemoval, { tone: 'primary', disabled }),
      button('cancel', 'Cancelar', () => ctx.go('back'), { tone: 'link', disabled }),
    ]
    const local = s.config.local, login = action.value === 'login', out: Node[] = []
    if (local) out.push(text('local', 'Entorno local de pruebas. Usa datos ficticios.', 'note'))
    if (s.config.google && !profile.value && login)
      out.push(button('google', 'Continuar con Google', () => c.run(async () => finish(await google.credential())), { disabled }))
    if (google.pending.value) out.push(button('cancelGoogle', 'Cancelar acceso con Google', google.cancel, { tone: 'link' }))
    if (!profile.value) {
      out.push(field('email', 'Correo electrónico', email, { input: 'email', placeholder: 'tu@correo.com', complete: 'email', max: 254 }))
      if (action.value !== 'reset') out.push(field('password', 'Contraseña', password,
        { input: 'password', max: 256, complete: action.value === 'register' ? 'new-password' : 'current-password' }))
      if (action.value === 'register' && !local) out.push(text('verification',
        'Te enviaremos un enlace de verificación. Después podrás crear tu perfil y elegir cómo proteger tu biblioteca.', 'hint'))
    }
    if (creating.value) out.push(
      field('handle', 'Nombre de usuario', handle, { input: 'handle', placeholder: 'usuario', max: 24, complete: 'username' }),
      field('name', 'Nombre visible', name, { placeholder: 'Cómo te verán tus amigos', max: 48 }),
      select('visibility', 'Cuenta', visibility, [{ value: 'private', label: 'Privada', icon: 'lock' }, { value: 'public', label: 'Pública', icon: 'globe' }], { segmented: true }),
      text('visibilityHint', visibility.value === 'private' ? 'Tú apruebas cada solicitud. Tu foto, biografía y contadores siguen visibles.' : 'También podrán visitar tu perfil quienes usen Openfy sin cuenta.', 'hint'),
      select('mode', 'Protección de la biblioteca', mode, [{ value: 'automatic', label: 'Recuperación automática' }, { value: 'advanced', label: 'Cifrado de extremo a extremo' }]),
      text('modeHint', mode.value === 'advanced' ? 'Guardarás un código antes de subir tu primera copia. Sin él ni otro equipo autorizado, no podrás recuperarla.' : 'Se combinarán tus favoritos, álbumes y listas del catálogo. El servicio podrá procesar esos datos. Tus archivos e historial se quedan aquí.', 'hint'),
      { kind: 'details', key: 'rules', label: 'Normas de la comunidad', text: rules },
      toggle('terms', 'Acepto las normas de la comunidad', accepted))
    out.push(button('submit', creating.value ? 'Crear perfil' : login ? 'Entrar en Openfy' : action.value === 'register' ? 'Enviar verificación' : 'Enviar correo',
      submit, { tone: 'primary', icon: 'next', submit: true, disabled }))
    if (!profile.value) {
      out.push(button('switch', login ? 'Crear cuenta de Openfy' : 'Volver al inicio de sesión', () => { action.value = login ? 'register' : 'login' }, { tone: 'link', disabled }))
      if (!local && login) out.push(
        button('reset', 'Olvidé mi contraseña', () => { action.value = 'reset' }, { tone: 'link', disabled }),
        button('verify', 'Reenviar verificación', () => { action.value = 'verify' }, { tone: 'link', icon: 'mail', disabled }))
    }
    return out
  }
  whenIdle(c, connect)
  return {
    view: () => ({ title: profile.value ? 'Crea tu perfil' : titles[action.value], back: 'Amigos', busy: s.busy, nodes: nodes() }),
    back: () => ctx.go('back'),
    dispose() { closed = true; google.cancel(); identity = undefined; password.value = '' },
  }
}
