import { ref, toRef } from 'vue'
import type { SocialController } from '../../client/controller'
import { permissionPreview, type PermissionQuery } from '../../client/permissions'
import type { Audience, Policy, VisibleProfile } from '../../shared/policy'
import { button, field, row, select, type Node, type Option } from './model'

/** Twin of AudiencePicker.vue. Each policy on the screen keeps its own search. */
export function audiences(c: SocialController) {
  const names = ref<Record<string, string>>({})
  const searches = new Map<string, { query: ReturnType<typeof ref<string>>, found: ReturnType<typeof ref<VisibleProfile[]>> }>()
  function state(key: string) {
    let item = searches.get(key)
    if (!item) searches.set(key, item = { query: ref<string>(''), found: ref<VisibleProfile[]>([]) })
    return item
  }
  function flip(rule: Policy, person: { id: string, handle?: string }) {
    if (rule.selected.includes(person.id)) rule.selected = rule.selected.filter(id => id !== person.id)
    else {
      if (person.handle) names.value = { ...names.value, [person.id]: person.handle }
      rule.selected = [...rule.selected, person.id]
    }
  }
  function nodes(key: string, label: string, rule: Policy, playlist = false): Node[] {
    const options: (Option & { value: Audience })[] = [
      { value: 'everyone', label: 'Todos, incluidos invitados' }, { value: 'members', label: 'Personas con cuenta' },
      { value: 'followers', label: 'Seguidores' }, { value: 'friends', label: 'Amigos' },
      { value: 'selected', label: 'Personas elegidas' }, { value: 'onlyMe', label: playlist ? 'Solo yo' : 'Nadie' }]
    const out = [select(key, label, toRef(rule, 'audience'), options)]
    if (rule.audience !== 'selected') return out
    const { query, found } = state(key), prefix = key + '.'
    for (const id of rule.selected) {
      const handle = names.value[id] || c.state.me?.audienceNames?.[id]
      out.push(row(prefix + 'remove.' + id, handle ? '@' + handle : 'Cuenta no disponible', () => flip(rule, { id }), { end: 'close', detail: 'Quitar de la selección' }))
    }
    out.push(
      field(prefix + 'query', 'Elegir personas', query as never, { input: 'search', placeholder: 'Buscar entre personas', max: 300 }),
      button(prefix + 'find', 'Buscar personas', async () => {
        const text = query.value!.trim()
        found.value = await c.request<VisibleProfile[]>('people', text ? { query: text } : { group: 'followers' })
      }, { icon: 'search' }),
      ...found.value!.map(p => row(prefix + 'person.' + p.id, p.name, () => flip(rule, p),
        { detail: '@' + p.handle, end: rule.selected.includes(p.id) ? 'check' : 'plus' })))
    return out
  }
  /** Twin of PermissionPreview.vue, read line by line. */
  function preview(key: string, query: Omit<PermissionQuery, 'names'>): Node {
    const { headers, rows, hint } = permissionPreview({ ...query, names: names.value })
    const lines = rows.map(r => {
      const open = headers.filter((_, i) => r.access[i])
      return r.label + ': ' + (open.length ? open.join(', ') : 'nada')
    })
    return { kind: 'details', key, label: 'Vista previa de los permisos', text: [...lines, '', hint].join('\n') }
  }
  return { nodes, preview }
}
