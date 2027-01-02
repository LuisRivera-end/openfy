import { ref } from 'vue'
import type { Report } from '../../service/model'
import type { Frames } from '../../client/media'
import { whenIdle, type FormContext } from './access'
import { moment } from './identity'
import { button, field, row, select, text, type Form, type Node, type Option } from './model'

/** Twin of ModerationPanel.vue, which remains the one of the web app. */
export function moderationForm(ctx: FormContext): Form {
  const c = ctx.client, s = c.state
  const items = ref<Report[]>(), item = ref<Report>(), file = ref<Frames>()
  const reason = ref(''), decision = ref('')
  async function load() { items.value = await c.request<Report[]>('moderation') }
  const open = (r: Report) => c.run(async () => {
    file.value = undefined
    reason.value = decision.value = ''
    item.value = r
    if (r.kind !== 'banner' && r.kind !== 'avatar') return
    const evidence = await c.request<Frames>('moderation/evidence', { id: r.id })
    if (item.value?.id === r.id) file.value = { ...evidence, id: 'evidence-' + r.id }
  })
  const resolve = () => c.run(async () => {
    if (!decision.value) throw new Error('Selecciona una acción.')
    if (!reason.value.trim()) throw new Error('Escribe el motivo de la decisión.')
    await c.request('moderation/resolve', { id: item.value!.id, decision: decision.value, reason: reason.value })
    item.value = file.value = undefined
    await load()
    s.notice = 'Decisión registrada.'
  })
  function review(r: Report): Node[] {
    const actions: Option[] = [{ value: '', label: 'Selecciona una acción' },
      r.automatic ? { value: 'approved', label: 'Aprobar recurso' } : { value: 'dismissed', label: 'Descartar denuncia' },
      { value: 'removed', label: 'Retirar contenido' }, { value: 'suspended', label: 'Suspender cuenta' }]
    const kind = r.kind === 'banner' ? 'banner' : 'avatar'
    return [
      text('target', r.text, 'heading'), text('cause', r.reason),
      ...(file.value ? [{ kind: 'portrait', key: 'evidence', owner: r.owner, name: r.text, [kind]: file.value.id, only: kind } as Node] : []),
      select('decision', 'Decisión', decision, actions, { disabled: s.busy }),
      field('reason', 'Motivo', reason, { input: 'multiline', max: 300 }),
      button('submit', 'Confirmar decisión', resolve, { tone: 'primary', icon: 'check', disabled: s.busy }),
    ]
  }
  function list(): Node[] {
    if (!items.value) return s.busy ? [] : [button('load', 'Reintentar', () => c.run(load), { icon: 'retry' })]
    if (!items.value.length) return [text('none', 'No hay denuncias ni imágenes por revisar.')]
    return items.value.map(r => row('report.' + r.id, r.text, () => open(r),
      { detail: (r.priority === 2 ? 'Prioritaria' : moment(r.created, false)) + ' · ' + r.reason, icon: r.automatic ? 'image' : 'flag', end: 'next', disabled: s.busy }))
  }
  whenIdle(c, () => c.run(load))
  return {
    view: () => ({ title: 'Revisiones pendientes', back: 'Volver', busy: s.busy, nodes: !s.me?.moderator ? [] : item.value ? review(item.value) : list() }),
    back() { if (item.value) item.value = file.value = undefined; else ctx.go('back') },
    async media(owner, id) { return item.value?.owner === owner && file.value?.id === id ? file.value : undefined },
  }
}
