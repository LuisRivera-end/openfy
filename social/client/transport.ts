import { record } from '../shared/catalog'
import { checksum, randomId } from '../shared/vault'
import type { Protection } from '../shared/policy'

export class SocialError extends Error {
  constructor(public code: string, message: string, public status = 0) { super(message) }
}
export type Login = { owner: string, device: string, session: string, mode: Protection }
export type Credential = { email?: string, password?: string, idToken?: string }
export type Configuration = { events?: number, local: boolean, firebase?: string, google: boolean, version: number }
export function accountScope(origin: string, owner: string) {
  if (!/^[\da-f]{32}$/.test(owner)) throw new Error('Cuenta de Openfy no válida.')
  return serviceOrigin(origin) + '/' + owner
}
export function serviceOrigin(raw: string) {
  const v = raw.trim().replace(/\/$/, '')
  if (!v) return ''
  let url: URL
  try { url = new URL(v) } catch { throw new Error('Escribe la dirección completa del servidor de Openfy.') }
  const local = url.protocol === 'http:' && ['127.0.0.1','localhost'].includes(url.hostname)
  if (url.origin !== v || !local && url.protocol !== 'https:') throw new Error('El servicio social necesita una dirección HTTPS sin ruta.')
  return url.origin
}
export class Transport {
  constructor(public origin: string, public auth?: Login) {}
  async configuration() {
    const cfg = await this.send<Configuration>('config')
    if (cfg.version !== 1 || typeof cfg.local !== 'boolean' ||
      cfg.local && !this.origin.startsWith('http://127.0.0.1:')) throw new Error('Servidor de Openfy incompatible.')
    return cfg
  }
  async send<T>(action: string, data: unknown = {}, op?: string): Promise<T> {
    const origin = serviceOrigin(this.origin)
    if (!origin) throw new SocialError('setup', 'Conecta el servicio de Openfy para continuar.')
    const controller = new AbortController()
    const timer = setTimeout(() => controller.abort(), action.startsWith('library') ? 60_000 : 20_000)
    const actor = this.auth
    try {
      const res = await fetch(origin + '/v1/' + action, { method: 'POST', credentials: 'omit', cache: 'no-store',
        redirect: 'error', signal: controller.signal, referrerPolicy: 'no-referrer',
        headers: { 'content-type': 'application/json', ...(actor && { authorization: 'Bearer ' + actor.session }),
          ...(op && { 'X-Openfy-Operation': op }) }, body: JSON.stringify(data) })
      const result = await res.json()
      if (actor !== this.auth || origin !== this.origin) throw new SocialError('changed', 'La sesión cambió.')
      if (!res.ok) throw new SocialError(String(result?.error || 'remote'), String(result?.message || 'Vuelve a intentarlo.'), res.status)
      return result as T
    } catch (err) {
      if (err instanceof SocialError) throw err
      throw new SocialError('offline', 'No se pudo conectar. Tus cambios se mantienen en este equipo.')
    } finally { clearTimeout(timer) }
  }
  async google(open: (url: string) => void, cancelled: () => boolean) {
    const secret = randomId() + randomId()
    const launch = await this.send<{ state: string, url: string }>('google/start', { proof: await checksum(secret) })
    const url = new URL(launch.url)
    if (url.origin !== 'https://accounts.google.com' || url.pathname !== '/o/oauth2/v2/auth') throw new Error('Dirección de Google no válida.')
    const proof = { secret, state: launch.state }
    const cancel = () => {
      void this.send('google/poll', { ...proof, cancel: true }).catch(() => {})
      throw new Error('Se canceló el acceso con Google.')
    }
    if (cancelled()) return cancel()
    try { open(launch.url) }
    catch (e) {
      void this.send('google/poll', { ...proof, cancel: true }).catch(() => {})
      throw e
    }
    for (let i = 0; i < 115 && !cancelled(); i++) {
      await new Promise(r => setTimeout(r, 2500))
      if (cancelled()) break
      const response = await this.send<{ idToken?: string, failure?: string }>('google/poll', proof)
      if (cancelled()) return cancel()
      if (response.failure === 'cancelled') throw new Error('Se canceló el acceso con Google.')
      if (response.failure === 'link') throw new Error('Entra con tu correo y vincula Google desde Cuenta.')
      if (response.failure) throw new Error('Google no pudo confirmar tu acceso. Vuelve a intentarlo.')
      if (response.idToken) return { idToken: response.idToken }
    }
    return cancel()
  }
  async email(config: Configuration, email: string, password: string, action: 'login'|'register'|'reset'|'verify'): Promise<Credential> {
    if (config.local) {
      if (!serviceOrigin(this.origin).startsWith('http://127.0.0.1:')) throw new Error('Las cuentas de prueba solo funcionan en este equipo.')
      if (action === 'reset' || action === 'verify') throw new Error('Las cuentas de ensayo locales no envían correos.')
      return { email, password }
    }
    if (!config.firebase) throw new Error('El inicio con correo aún no está disponible.')
    const send = async (method: string, fields: object) => {
      const res = await fetch('https://identitytoolkit.googleapis.com/v1/accounts:' + method + '?key=' +
        encodeURIComponent(config.firebase!), { method: 'POST', credentials: 'omit', referrerPolicy: 'no-referrer',
          redirect: 'error', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(fields) })
      if (!res.ok) throw new Error('Comprueba tu correo y contraseña o solicita recuperar el acceso.')
      return record(await res.json())
    }
    if (action === 'reset') { await send('sendOobCode', { requestType: 'PASSWORD_RESET', email }); return {} }
    const data = await send(action === 'register' ? 'signUp' : 'signInWithPassword', { email, password, returnSecureToken: true })
    if (typeof data.idToken !== 'string') throw new Error('Vuelve a iniciar sesión.')
    if (action === 'register' || action === 'verify') {
      await send('sendOobCode', { requestType: 'VERIFY_EMAIL', idToken: data.idToken })
      return {}
    }
    return { idToken: data.idToken }
  }
}
