import { ref, toRef } from 'vue'
import type { ConflictChoice } from '../../shared/catalog'
import type { Protection } from '../../shared/policy'
import { recoveryCode, validRecovery } from '../../shared/vault'
import type { FormContext } from './access'
import { identity } from './identity'
import { button, field, row, select, text, toggle, type Form, type Node, type Option } from './model'

const count = (n: number, one: string, many: string) => n + ' ' + (n === 1 ? one : many)

/** Twin of the private library page in SettingsPanel.vue, which remains the one of the web app. */
export function backupForm(ctx: FormContext): Form {
  const c = ctx.client, s = c.state
  const code = ref(''), generated = ref(''), saved = ref(false), shown = ref(false)
  const mode = ref<Protection>(), required = ref(false), combine = ref(false)
  const choices = ref<Record<string, ConflictChoice | ''>>({})
  const who = identity(ctx)
  const existing = () => s.me?.mode === 'advanced' && s.me.libraryRev > 0
  function prepare() { generated.value = recoveryCode(); saved.value = false }
  function protect(next: Protection) {
    mode.value = next
    if (next === 'advanced') prepare()
    else generated.value = ''
  }
  const undecided = () => s.conflicts.some(item => !choices.value[item.key])
  const sync = () => c.run(async () => {
    const key = generated.value || code.value.trim()
    if (generated.value && !saved.value) throw new Error('Guarda tu código antes de continuar.')
    if (s.locked && !validRecovery(key)) throw new Error('Escribe tu código completo.')
    try {
      await c.synchronize({ force: true, mode: mode.value, code: key || undefined,
        resolve: s.conflicts.length ? { ...choices.value } as Record<string, ConflictChoice> : undefined })
    } catch (e) {
      if ((e as { code?: string }).code === 'reauth') required.value = true
      throw e
    }
    await c.refresh()
    choices.value = {}
    generated.value = code.value = ''
    mode.value = undefined
    shown.value = false
    if (!s.sync) s.notice = 'Biblioteca sincronizada.'
  })
  const verify = (google: boolean) => c.run(async () => {
    await c.request('reauth', await who.credentials(google))
    if (s.me?.googleLinked === undefined && s.config?.google) await c.refresh()
    required.value = false
    s.notice = 'Identidad confirmada. Ya puedes aplicar el cambio.'
  })
  function conflicts(disabled: boolean): Node[] {
    return s.conflicts.flatMap(({ key, local, remote }) => {
      if (!(key in choices.value)) choices.value[key] = ''
      const options: (Option & { value: ConflictChoice | '' })[] = [{ value: '', label: 'Selecciona una opción' }]
      if (local && remote) options.push({ value: 'both', label: 'Conservar ambas por separado' })
      options.push({ value: 'remote', label: remote ? 'Usar la de mi cuenta' : 'Mantener la eliminación de mi cuenta' },
        { value: 'local', label: local ? 'Usar la de este equipo' : 'Eliminar también la de mi cuenta' })
      const describe = (list?: { name: string, trackIds: string[] }) => list ? list.name + ' (' + list.trackIds.length + ')' : 'Eliminada'
      return [
        text('conflict.' + key, (local || remote)?.name ?? '', 'heading'),
        text('conflict.' + key + '.about', 'En este equipo · ' + describe(local) + '\nEn tu cuenta · ' + describe(remote), 'note'),
        select('conflict.' + key + '.choice', 'Versión para la biblioteca privada', toRef(choices.value, key) as never, options, { disabled }),
      ]
    })
  }
  function nodes(): Node[] {
    const me = s.me!, disabled = s.busy, advanced = me.mode === 'advanced', out: Node[] = [
      ...who.waiting(),
      text('about', 'Sincroniza los favoritos, álbumes y listas del catálogo. El audio, los archivos importados y el historial permanecen en el dispositivo.')]
    if (s.otherLibrary && !s.locked) out.push(
      text('other', 'La biblioteca de este dispositivo está vinculada a otra cuenta. Tu música se mantiene separada.', 'note'),
      toggle('combine', 'Tengo permiso para añadir esta biblioteca a mi cuenta y sincronizar aquí los próximos cambios.', combine, { disabled }),
      button('merge', 'Combinar bibliotecas', () => c.run(() => c.synchronize({ combine: true, force: true })), { disabled: disabled || !combine.value }))
    out.push({ kind: 'row', key: 'state', label: advanced ? 'Cifrado de extremo a extremo' : 'Recuperación automática', detail: s.locked ? 'Bloqueada' : 'Versión ' + me.libraryRev, icon: 'lock' })
    if (s.locked && existing()) out.push(
      field('code', 'Código de recuperación', code, { input: 'password', placeholder: 'Código de otro dispositivo', max: 120 }),
      text('codeHint', 'En otro equipo autorizado, abre Biblioteca privada y pulsa «Mostrar código». Recuperar la contraseña no abre esta copia.', 'hint'))
    if (generated.value) out.push(
      text('generatedHint', 'Guarda este código fuera de Openfy. Si pierdes todos los equipos autorizados y el código, la copia privada quedará inaccesible.'),
      { kind: 'code', key: 'generated', label: 'Código de recuperación', text: generated.value },
      toggle('saved', 'Guardé el código en un lugar seguro', saved, { disabled }))
    else if (!s.locked && !mode.value && !s.conflicts.length) {
      out.push(text('count', [count(s.cloud.favorites.length, 'favorito', 'favoritos'), count(s.cloud.savedAlbums.length, 'álbum', 'álbumes'), count(s.cloud.playlists.length, 'lista privada', 'listas privadas')].join(' · ')))
      if (advanced) out.push(button('show', shown.value ? 'Ocultar código' : 'Mostrar código', () => { shown.value = !shown.value }, { tone: 'link', icon: 'eye' }))
      if (advanced && shown.value) out.push({ kind: 'code', key: 'recovery', label: 'Código de recuperación', text: c.backup.code ?? '' })
      out.push(row('protect', advanced ? 'Volver a recuperación automática' : 'Activar cifrado de extremo a extremo', () => protect(advanced ? 'automatic' : 'advanced'), { icon: 'lock', end: 'next', disabled }),
        button('export', 'Exportar copia sin cifrar', () => c.run(() => c.host.exportFile(s.cloud)), { tone: 'link', icon: 'download', disabled }))
    }
    if (mode.value === 'automatic') out.push(text('automaticHint', 'Al confirmar, el servicio podrá procesar los metadatos de tu biblioteca privada. Solo tú podrás abrirla en Openfy.', 'note'))
    if (mode.value === 'advanced') out.push(text('advancedHint', 'La copia nueva se verificará antes de sustituir la anterior. El proveedor puede conservar respaldos históricos durante siete días.', 'hint'))
    if (s.sync) out.push(text('sync', s.sync, 'hint', { live: true }))
    out.push(...conflicts(disabled), button('submit', s.conflicts.length ? 'Aplicar a mi biblioteca privada' : mode.value || generated.value ? 'Confirmar protección' : s.locked ? 'Desbloquear' : 'Sincronizar ahora',
      sync, { tone: 'primary', icon: s.locked ? 'lock' : mode.value || generated.value || s.conflicts.length ? 'check' : 'retry', submit: !required.value, disabled: disabled || !!generated.value && !saved.value || undecided() }))
    if (mode.value) out.push(button('cancel', 'Cancelar', () => { generated.value = ''; mode.value = undefined }, { tone: 'link', disabled }))
    if (required.value) out.push(...who.nodes(verify, 'Verificar', 'Confirmar con Google', disabled))
    return out
  }
  if (s.me?.mode === 'advanced' && !existing()) prepare()
  return {
    view: () => ({ title: 'Biblioteca privada', back: 'Volver', busy: s.busy, nodes: s.me ? nodes() : [] }),
    back: () => ctx.go('back'),
    dispose() { who.cancel(); who.clear(); generated.value = code.value = '' },
  }
}
