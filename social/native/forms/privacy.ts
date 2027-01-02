import { reactive, ref, toRef } from 'vue'
import { SocialError } from '../../client/transport'
import { signals, type ListPolicy, type SelfProfile, type VisibleProfile } from '../../shared/policy'
import { randomId } from '../../shared/vault'
import type { FormContext } from './access'
import { audiences } from './audience'
import { button, row, select, text, toggle, type Form, type Node } from './model'

const copy = <T>(value: T): T => JSON.parse(JSON.stringify(value))
const labels = { online: 'En línea', now: 'Escuchando ahora', last: 'Última canción · 24 h' }
type Decision = ''|'accept'|'reject'|'block'

/** Twin of the privacy page in SettingsPanel.vue, which remains the one of the web app. */
export function privacyForm(ctx: FormContext): Form {
  const c = ctx.client, s = c.state
  const draft = reactive<SelfProfile>(copy(s.me!))
  const stale = ref(false), review = ref(false)
  const followers = ref<VisibleProfile[]>(), requests = ref<VisibleProfile[]>([])
  const rules = ref<Record<string, { version: number, rule: ListPolicy, name: string }>>({})
  const decisions = ref<Record<string, Decision>>({})
  const picker = audiences(c)
  let closed = false

  async function reload() {
    await c.refresh()
    Object.assign(draft, copy(s.me!))
    followers.value = undefined
    stale.value = review.value = false
  }
  async function reviewFollowers() { followers.value = followers.value ? undefined : await c.group('followers') }
  async function removeFollower(p: VisibleProfile) {
    await c.mutate('relationship', { id: p.id, version: s.me!.version, change: 'remove' }, randomId())
    draft.version = s.me!.version
    followers.value = followers.value?.filter(item => item.id !== p.id)
    s.notice = 'Se retiró a @' + p.handle + ' de tus seguidores.'
  }
  async function unblock(id: string) {
    await c.mutate('relationship', { change: 'unblock', id }, randomId())
    draft.version = s.me!.version
  }
  const undecided = () => review.value && requests.value.some(p => !decisions.value[p.id])
  async function save() {
    if (draft.visibility === 'public' && s.me!.visibility === 'private' && !review.value) {
      requests.value = await c.group('incoming')
      decisions.value = Object.fromEntries(requests.value.map(p => [p.id, '']))
      rules.value = Object.fromEntries((s.me!.lists || []).filter(p => p.rule)
        .map(p => [p.id, { version: p.version, name: p.name, rule: copy(p.rule!) }]))
      review.value = true
      return
    }
    if (stale.value || undecided()) return
    const { version, visibility, privacy, search, discover, home } = draft
    const next = await c.request<SelfProfile>('profile/update', { version, visibility, privacy: copy(privacy), search, discover, home,
      reviewed: review.value, requests: copy(decisions.value), lists: copy(rules.value) }).catch(e => {
      if (e instanceof SocialError && (e.code === 'conflict' || e.code === 'review')) stale.value = true
      throw e
    })
    await c.refresh(next)
    if (closed) return
    ctx.go('mine')
    s.notice = 'Cambios guardados.'
  }
  function audience(): Node[] {
    return [
      text('musicTitle', 'Quién puede ver tu música', 'heading'),
      ...signals.flatMap(signal => picker.nodes('audience.' + signal, labels[signal], draft.privacy[signal])),
      text('privateHint', 'La sesión privada oculta las tres señales en todos tus dispositivos' + (c.host.platform === 'Windows' ? ' y en Discord' : '') + '. El historial permanece en tu equipo.', 'hint'),
      picker.preview('preview', { me: s.me!, visibility: draft.visibility, privacy: draft.privacy, privateSession: s.pending || s.privateUntil > s.now }),
    ]
  }
  function account(disabled: boolean): Node[] {
    const hidden = draft.visibility === 'private', out: Node[] = [
      select('visibility', 'Cuenta', toRef(draft, 'visibility'), [{ value: 'private', label: 'Privada', icon: 'lock' }, { value: 'public', label: 'Pública', icon: 'globe' }], { segmented: true }),
      text('visibilityHint', hidden ? 'Solo tus seguidores aprobados verán música. Conservas a tus seguidores actuales.' : 'Tu perfil se podrá visitar sin iniciar sesión. Un bloqueo no identifica a quien vuelve como invitado.', 'hint'),
    ]
    if (hidden && s.me!.followers.length) {
      out.push(button('followers', followers.value ? 'Ocultar seguidores' : 'Revisar seguidores', () => c.run(reviewFollowers), { tone: 'link', disabled }))
      if (followers.value) out.push(
        text('followersHint', 'Retirar a alguien se aplica en el momento, incluso si sales sin guardar los demás cambios.', 'hint'),
        ...followers.value.map(p => row('follower.' + p.id, '@' + p.handle, () => c.run(() => removeFollower(p)), { detail: 'Retirar', end: 'close', disabled })))
    }
    out.push(
      select('search', 'Aparecer en búsquedas', toRef(draft, 'search'), [{ value: 'name', label: 'Nombre y @usuario' }, { value: 'exact', label: 'Solo @usuario exacto' }, { value: 'hidden', label: 'Oculto' }]),
      toggle('discover', 'Permitir «Conectar cerca» al abrirlo', toRef(draft, 'discover')),
      toggle('home', 'Mostrar a mis amigos en Inicio', toRef(draft, 'home')))
    return out
  }
  function publications(): Node[] {
    const lists = Object.entries(rules.value), out: Node[] = [text('listsTitle', 'Listas compartidas', 'heading')]
    if (!lists.length) out.push(text('noLists', 'No hay listas compartidas.'))
    for (const [id, { rule, name }] of lists) {
      const key = 'list.' + id
      out.push(
        ...picker.nodes(key, name, rule, true),
        toggle(key + '.listed', 'Mostrar en el perfil', toRef(rule, 'listed')),
        toggle(key + '.follow', 'Permitir que la sigan', toRef(rule, 'follow')),
        select(key + '.copy', 'Quién puede copiar', toRef(rule, 'copy'), [{ value: 'readers', label: 'Todos con acceso' }, { value: 'members', label: 'Con cuenta y acceso' }, { value: 'none', label: 'Nadie' }]),
        picker.preview(key + '.preview', { me: s.me!, visibility: draft.visibility, rule }))
    }
    out.push(text('requestsTitle', 'Solicitudes pendientes', 'heading'))
    if (!requests.value.length) out.push(text('noRequests', 'No hay solicitudes pendientes.'))
    for (const p of requests.value) out.push(select('request.' + p.id, '@' + p.handle + (p.rel.follower ? ' · Tendrás una nueva amistad si aceptas' : ''),
      toRef(decisions.value, p.id) as never, [{ value: '', label: 'Decidir' }, { value: 'accept', label: 'Aceptar' }, { value: 'reject', label: 'Descartar' }, { value: 'block', label: 'Bloquear' }]))
    return out
  }
  function nodes(): Node[] {
    const disabled = s.busy, me = s.me!, out: Node[] = []
    if (stale.value) out.push(
      text('stale', 'Hay una versión más reciente. Si actualizas, se descartarán los cambios sin guardar de esta pantalla.', 'note'),
      button('reload', 'Cargar la versión actual', () => c.run(reload), { icon: 'retry', disabled }))
    if (review.value) {
      if (draft.anthem) out.push(text('anthem', 'Tu canción «' + draft.anthem.title + '» también aparecerá en el perfil público.', 'note'))
      out.push(text('review', 'Comprueba qué quedará visible. Elige qué hacer con cada solicitud antes de confirmar.', 'note'), ...audience(), ...publications())
    } else out.push(...account(disabled), ...audience())
    const opening = draft.visibility === 'public' && me.visibility === 'private'
    out.push(button('submit', review.value ? 'Confirmar cuenta pública' : opening ? 'Revisar antes de abrir' : 'Guardar privacidad', () => c.run(save),
      { tone: 'primary', icon: review.value || !opening ? 'check' : 'next', disabled: disabled || stale.value || undecided() }))
    if (!review.value && me.blocked.length) out.push(text('blockedTitle', 'Personas bloqueadas', 'heading'),
      ...me.blocked.map(p => row('blocked.' + p.id, '@' + p.handle, () => c.run(() => unblock(p.id)), { detail: 'Desbloquear', end: 'close', disabled })))
    return out
  }
  return {
    view: () => ({ title: review.value ? 'Antes de abrir tu cuenta' : 'Privacidad', back: 'Volver', busy: s.busy, nodes: s.me ? nodes() : [] }),
    back() { if (review.value) review.value = false; else ctx.go('back') },
    dispose() { closed = true },
  }
}
