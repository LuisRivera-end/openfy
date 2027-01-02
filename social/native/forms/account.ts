import { nextTick, ref } from 'vue'
import type { DeviceItem } from '../../client/controller'
import { SocialError } from '../../client/transport'
import type { FormContext } from './access'
import { identity, moment } from './identity'
import { button, field, row, select, text, toggle, type Form, type Node, type Sheet } from './model'

/** Twin of the account and removal pages in SettingsPanel.vue, which remain the ones of the web app. */
export function accountForm(ctx: FormContext): Form {
  const c = ctx.client, s = c.state
  const devices = ref<DeviceItem[]>([])
  const removing = ref(false), leaving = ref(false), required = ref(false)
  const confirmation = ref(''), choice = ref<'keep'|'export'|'delete'>('keep')
  const exported = ref<number>(), verified = ref(false)
  const who = identity(ctx)
  let closed = false

  const canDelete = () => confirmation.value === s.me?.handle &&
    (choice.value !== 'export' || verified.value && exported.value === s.me.libraryRev)
  async function load() { devices.value = await c.request<DeviceItem[]>('devices') }
  const manage = (d: DeviceItem, revoke: boolean) => c.run(async () => {
    await c.mutate(revoke ? 'device/revoke' : 'device/activity', { id: d.id, enabled: !d.enabled })
    await load()
    if (!revoke) await c.pulse(true)
  })
  const verify = (google: boolean, link = false) => c.run(async () => {
    const credentials = await who.credentials(google)
    if (closed) return
    try {
      await c.request(link ? 'link' : 'reauth', credentials)
      if (link || s.me?.googleLinked === undefined && s.config?.google) await c.refresh()
    } catch (e) {
      if (link && e instanceof SocialError && e.code === 'reauth') required.value = true
      throw e
    }
    required.value = false
    s.notice = link ? 'Acceso vinculado.' : 'Identidad confirmada. Ya puedes aplicar el cambio.'
  })
  const save = () => c.run(async () => {
    verified.value = false
    exported.value = undefined
    await c.synchronize({ force: true })
    await c.refresh()
    if (s.locked || s.sync || s.conflicts.length) throw new Error('Desbloquea y sincroniza tu biblioteca antes de exportarla.')
    const revision = s.me!.libraryRev
    await c.host.exportFile(s.cloud)
    exported.value = revision
  })
  const remove = (google: boolean) => c.run(async () => {
    const credentials = await who.credentials(google)
    if (closed) return
    if (!canDelete()) throw new Error('Revisa tus opciones antes de borrar la cuenta.')
    if (choice.value !== 'delete') {
      await c.refresh()
      if (s.locked || s.sync || s.conflicts.length || c.backup.rev !== s.me!.libraryRev || !canDelete())
        throw new Error('Tu copia cambió. Sincronízala y comprueba que tienes la última versión antes de continuar.')
      if (choice.value === 'keep') await c.host.save(s.cloud)
    }
    const result = await c.request<{ pendingIdentities?: number }>('delete', { ...credentials, confirm: confirmation.value,
      ...(choice.value !== 'delete' && { libraryRev: c.backup.rev }) })
    await c.forget()
    // The session leaves this form by itself and clears its messages.
    await nextTick()
    await ctx.go('friends')
    s.notice = result.pendingIdentities ? 'Perfil y biblioteca eliminados. Vuelve a entrar con cada acceso pendiente para completar su baja.' : 'Se ha eliminado tu cuenta de Openfy.'
  })
  function removal(disabled: boolean): Node[] {
    const out: Node[] = [
      text('removeAbout', 'Se eliminarán el perfil, el respaldo, tus relaciones y tus publicaciones. Los archivos musicales originales y las copias ya autorizadas de otras personas no se borrarán.', 'note'),
      select('choice', 'En este dispositivo', choice, [{ value: 'keep', label: 'Conservar una copia como invitado' }, { value: 'export', label: 'Exportar antes de borrar' }, { value: 'delete', label: 'Eliminar sin conservar el respaldo' }], { disabled })]
    if (choice.value === 'export') {
      out.push(button('export', 'Exportar biblioteca', save, { icon: 'download', disabled }),
        text('exportHint', 'El archivo contiene los metadatos de tu biblioteca sin cifrar. Guárdalo en un lugar privado.', 'hint'))
      if (exported.value !== undefined && exported.value === s.me!.libraryRev) out.push(toggle('verified', 'Comprobé que se guardó el archivo', verified))
    }
    return [...out, field('confirmation', 'Escribe ' + s.me!.handle + ' para confirmar', confirmation, { input: 'handle', max: 24 }),
      ...who.nodes(remove, 'Eliminar definitivamente', 'Confirmar eliminación con Google', disabled || !canDelete(), true)]
  }
  function account(disabled: boolean): Node[] {
    const me = s.me!, out: Node[] = [text('sessions', 'Sesiones abiertas', 'heading'),
      text('sessionsHint', 'Cerrar una sesión de Openfy conserva la sincronización local por Wi-Fi con el PC.', 'hint')]
    for (const d of devices.value) {
      const key = 'device.' + d.id
      out.push({ kind: 'row', key, label: d.name + (d.id === me.device ? ' · Este equipo' : ''), detail: 'Inicio de sesión · ' + moment(d.created), icon: 'lock' },
        { kind: 'toggle', key: key + '.activity', label: 'Compartir actividad', value: d.enabled, disabled, run: () => manage(d, false) })
      if (d.id !== me.device) out.push(button(key + '.close', 'Cerrar sesión en este dispositivo', () => manage(d, true), { tone: 'link', disabled }))
    }
    if (s.config?.google && me.googleLinked) out.push({ kind: 'row', key: 'google', label: 'Google vinculado', icon: 'globe', end: 'check' })
    else if (s.config?.google && me.googleLinked === false)
      out.push(row('google', 'Vincular Google', () => verify(true, true), { icon: 'globe', end: 'next', disabled: disabled || required.value }))
    if (required.value) out.push(...who.nodes(verify, 'Verificar', 'Confirmar con Google', disabled))
    out.push(button('signout', 'Cerrar sesión', () => { leaving.value = true }, { icon: 'logout', disabled }),
      button('delete', 'Eliminar cuenta', () => { s.error = s.notice = ''; removing.value = true }, { tone: 'danger', icon: 'trash', disabled }))
    return out
  }
  function sheet(): Sheet | undefined {
    if (!leaving.value) return
    return { key: 'leave', title: '¿Cerrar sesión?', locked: s.busy, nodes: [
      // Keep this text in step with SignOutDialog.vue and ConfirmSignOutAsync in MainWindow.Profile.cs.
      text('leaveText', 'Tu música y tus descargas seguirán en este dispositivo. Para volver a usar tu cuenta tendrás que iniciar sesión.'),
      button('leaveConfirm', 'Cerrar sesión', async () => { await c.run(() => c.logout()); leaving.value = false }, { tone: 'danger', icon: 'logout', disabled: s.busy }),
      button('leaveCancel', 'Cancelar', () => { leaving.value = false }, { disabled: s.busy })] }
  }
  void load().catch(e => { if (!closed) s.error = (e as Error).message })
  return {
    view: () => ({ title: removing.value ? 'Eliminar cuenta' : 'Cuenta y sesiones', back: 'Volver', busy: s.busy,
      nodes: s.me ? [...who.waiting(), ...(removing.value ? removal(s.busy) : account(s.busy))] : [], sheet: sheet() }),
    back() {
      if (leaving.value) { if (!s.busy) leaving.value = false }
      else if (removing.value) {
        confirmation.value = ''
        who.clear()
        exported.value = undefined
        verified.value = removing.value = false
      } else ctx.go('back')
    },
    dispose() { closed = true; who.cancel(); who.clear() },
  }
}
