import { create } from 'qrcode/lib/core/qrcode'
import { onScopeDispose, ref, watch } from 'vue'
import { errorMessage, formatInvite, parseInvite } from '../../client/host'
import { fetchFrames } from '../../client/media'
import { cancelInvite, getInvite, offlineHandle, pendingFor, rememberInvite, resolveInvite, updateInvites, type SavedEncounter } from '../../client/near'
import { SocialError } from '../../client/transport'
import type { VisibleProfile } from '../../shared/policy'
import type { FormContext } from './access'
import { moment } from './identity'
import { actions, button, field, row, text, type Form, type Node } from './model'

/** Twin of NearPanel.vue, which remains the one of the web app. Each app scans with its own camera. */
export function nearForm(ctx: FormContext): Form {
  const c = ctx.client, s = c.state
  const code = ref(''), typed = ref(''), permission = ref('')
  const listening = ref(false), offline = ref(false)
  const people = ref<VisibleProfile[]>([]), pending = ref<SavedEncounter[]>([]), unknown = ref<string[]>([])
  const unresolved = ref<SavedEncounter>()
  let current = '', own = '', serial = 0, open = true
  let timer: ReturnType<typeof setTimeout> | undefined
  const shown = () => !!c.host.near && (s.me?.discover ?? s.offlineDiscovery)
  async function start() {
    if (!open || !shown() || !s.foreground) return
    const id = ++serial
    permission.value = ''
    try {
      let next: string, local = false
      const handle = await offlineHandle()
      try { next = (await c.request<{ id: string }>('near/start', { secret: handle.secret })).id }
      catch (e) {
        if (!(e instanceof SocialError && e.code === 'offline')) throw e
        next = handle.id
        local = true
      }
      if (serial !== id || !open || !s.foreground || !shown()) {
        if (!local) void c.request('near/stop', { id: next }).catch(() => undefined)
        return
      }
      offline.value = local
      own = handle.secret
      current = next
      listening.value = true
      c.host.near?.(next)
      timer = setTimeout(() => { stop(); void start() }, 75000)
    } catch (e) { if (serial === id) permission.value = errorMessage(e) }
  }
  function stop() {
    serial++
    clearTimeout(timer)
    c.host.near?.('')
    if (current && !offline.value) void c.request('near/stop', { id: current }).catch(() => undefined)
    current = own = ''
    s.near = ''
    listening.value = false
    people.value = []
    unknown.value = []
  }
  watch(() => shown() && s.foreground, visible => { if (visible) void start(); else stop() })
  function anonymous(id: string) {
    if (!unknown.value.includes(id) && !pending.value.some(item => item.id === id)) unknown.value = [...unknown.value.slice(-9), id]
  }
  watch(() => s.near, async id => {
    if (!listening.value || !id) return
    if (!/^[0-9a-f]{32}$/.test(id)) { permission.value = id; return }
    if (id === current) return
    if (offline.value) return anonymous(id)
    const before = serial
    try {
      const profile = await c.request<VisibleProfile>('near/resolve', { id, self: current })
      if (before === serial && listening.value && !people.value.some(p => p.id === profile.id)) people.value = [...people.value, profile]
    } catch (e) {
      // A peer may be offline. Never distinguish an expired or blocked peer from an unknown ID.
      if (before === serial && listening.value && e instanceof SocialError && (e.code === 'offline' || e.status === 404)) anonymous(id)
    }
  })
  async function discard(item: SavedEncounter, outgoing = false) {
    pending.value = await cancelInvite(c, item, outgoing)
    if (outgoing) code.value = ''
    if (pending.value.some(p => p.id === item.id && p.cancelling))
      s.notice = 'Cancelación pendiente. La invitación o el encuentro pueden seguir activos hasta que el servicio lo confirme.'
    else s.notice = item.type === 'invitation' && !outgoing && !item.cancelling ? 'Invitación descartada.' : 'Cancelación confirmada.'
  }
  async function revoke() {
    const id = parseInvite(code.value)
    if (id) await discard({ id, type: 'invitation', created: Date.now() }, true)
  }
  async function remember(id: string, type: SavedEncounter['type']) {
    if (type === 'proximity' && (!own || !listening.value || !unknown.value.includes(id))) return
    pending.value = await rememberInvite(c, { id, type, created: Date.now(), own: type === 'proximity' ? own : undefined })
    unresolved.value = undefined
    unknown.value = unknown.value.filter(value => value !== id)
    s.notice = 'Encuentro guardado. Comprobaremos el acceso al recuperar la conexión.'
    if (type === 'proximity' && s.online) await updateInvites(c).catch(() => undefined)
  }
  async function redeem(item: SavedEncounter) {
    try {
      const p = await resolveInvite(c, item)
      await rememberInvite(c, item, true)
      if (open) ctx.go('profile', p.id)
    } catch (e) {
      if (e instanceof SocialError && e.status === 404 && item.type === 'invitation' && !pending.value.some(p => p.id === item.id)) unresolved.value = item
      else if (e instanceof SocialError && e.code === 'offline') {
        pending.value = await rememberInvite(c, item)
        s.notice = 'Encuentro guardado. Se comprobará el acceso al recuperar la conexión.'
      } else s.error = errorMessage(e)
    }
  }
  function visit() {
    unresolved.value = undefined
    const id = parseInvite(typed.value)
    if (!id) { s.error = 'Usa una invitación social de Openfy. Los códigos para sincronizar la biblioteca se abren en Ajustes.'; return }
    return c.run(() => redeem({ id, type: 'invitation', created: Date.now() }))
  }
  watch(() => s.scan, raw => { if (raw) { typed.value = raw; s.scan = ''; void visit() } })
  async function copy() {
    const done = await ctx.copy?.(code.value).then(() => true, () => false)
    s.notice = done ? 'Invitación copiada.' : 'Selecciona y copia el código que aparece debajo del QR.'
  }
  async function share() {
    if (!ctx.share) return copy()
    await ctx.share(code.value, 'Openfy').catch(copy)
  }
  async function saved() {
    const version = s.inviteRevision, entries = await pendingFor(c)
    if (!open || version !== s.inviteRevision || !c.transport.auth) return
    if (pending.value.some(item => item.cancelling) && !entries.some(item => item.cancelling) && s.notice.startsWith('Cancelación pendiente')) s.notice = 'No quedan cancelaciones pendientes.'
    pending.value = entries
  }
  const load = () => void saved().catch(e => { if (open) s.error = errorMessage(e) })
  watch(() => s.inviteRevision, load)
  // The network returned: a radio that started alone registers now with the service.
  watch(() => s.online, online => {
    if (!online) return
    load()
    if (offline.value) { stop(); void start() }
  })
  onScopeDispose(() => { stop(); open = false })
  load()
  void start()

  function invitation(disabled: boolean): Node[] {
    const { modules } = create(code.value, { errorCorrectionLevel: 'M' })
    return [
      { kind: 'qr', key: 'qr', label: 'Código de invitación social de un solo uso', size: modules.size, bits: Array.from(modules.data, bit => bit ? '1' : '0').join('') },
      text('qrHint', 'Válido para una persona durante un máximo de 24 horas.', 'hint'),
      { kind: 'code', key: 'code', label: 'Código de la invitación', text: code.value },
      button('share', ctx.share ? 'Compartir invitación' : 'Copiar invitación', () => c.run(share), { icon: ctx.share ? 'share' : 'copy', disabled }),
      button('revoke', 'Cancelar invitación', () => c.run(revoke), { tone: 'link', icon: 'close', disabled }),
    ]
  }
  function nodes(): Node[] {
    const disabled = s.busy, out: Node[] = []
    if (shown()) {
      out.push(text('state', permission.value || (offline.value ? 'Sin conexión. Para volver a encontrarse, ambos deben guardar el encuentro.' : 'Abre esta pantalla en ambos dispositivos. Solo serás visible mientras esté abierta.'), 'body', { live: true }))
      if (listening.value && !permission.value) out.push({ kind: 'progress', key: 'radar', label: 'Buscando personas cerca' })
      out.push(...people.value.map(p => row('near.' + p.id, p.name, () => ctx.go('profile', p.id), { detail: '@' + p.handle, end: 'next', face: { owner: p.id, name: p.name, avatar: p.avatar?.id, color: p.mood?.color } })))
      if (unknown.value.length && !offline.value) out.push(text('unknownHint', 'Hay dispositivos sin identificar. Si alguno está sin conexión, ambos pueden guardar el encuentro durante 24 horas.', 'hint'))
      out.push(...unknown.value.map((id, i) => row('unknown.' + id, 'Dispositivo cercano ' + (i + 1), () => c.run(() => remember(id, 'proximity')), { detail: 'Guardar encuentro', end: 'plus', disabled })))
    } else out.push(text('state', c.host.near ? 'Activa la detección en Privacidad para encontrar dispositivos cercanos.' : 'Comparte una invitación o pega la que te enviaron. En dispositivos compatibles también puedes detectar a personas cercanas.', 'hint'))
    out.push(actions('tools', [
      { key: 'invite', label: code.value ? 'Nuevo código' : 'Mostrar mi QR', icon: 'qr', tone: 'primary', disabled, run: () => c.run(async () => { code.value = formatInvite(await getInvite(c)) }) },
      !!c.host.scan && { key: 'scan', label: 'Escanear QR', icon: 'camera', disabled, run: () => c.host.scan!() }]))
    if (code.value) out.push(...invitation(disabled))
    out.push(field('invitation', 'Invitación', typed, { input: 'handle', placeholder: 'Pega aquí el código de Openfy', max: 200 }), button('submit', 'Abrir invitación', visit, { icon: 'next', submit: true, disabled }))
    if (unresolved.value) out.push(
      text('unresolved', 'La invitación no está disponible. Si se creó sin conexión, puedes guardarla durante 24 horas para comprobarla más tarde.', 'note'),
      actions('unresolvedTools', [
        { key: 'keep', label: 'Guardar invitación', icon: 'plus', disabled, run: () => c.run(() => remember(unresolved.value!.id, 'invitation')) },
        { key: 'drop', label: 'Descartar', icon: 'close', run: () => { unresolved.value = undefined } }]))
    if (pending.value.length) out.push(text('pendingTitle', 'Encuentros pendientes', 'heading'), ...pending.value.map(p => p.cancelling ?
      row('pending.' + p.id, 'Reintentar cancelación', () => c.run(() => discard(p)), { detail: moment(p.created), end: 'retry', disabled }) :
      row('pending.' + p.id, 'Comprobar', () => c.run(() => redeem(p)), { detail: moment(p.created), disabled,
        actions: [{ key: 'discard.' + p.id, label: 'Descartar encuentro', icon: 'close', disabled, run: () => c.run(() => discard(p)) }] })))
    return out
  }
  return {
    view: () => ({ title: 'Conectar cerca', back: 'Amigos', busy: s.busy, nodes: nodes() }),
    back: () => ctx.go('back'),
    async media(owner, id, kind) {
      if (kind === 'avatar' && people.value.some(p => p.id === owner && p.avatar?.id === id)) return fetchFrames(c, owner, id, kind, false)
    },
  }
}
