import { canCopy, emptyGraph, permits, signals, type ListPolicy, type Privacy, type SelfProfile, type Visibility } from '../shared/policy'

export interface PermissionQuery {
  me: SelfProfile, visibility: Visibility, rule?: ListPolicy, privacy?: Privacy,
  names: Record<string, string>, privateSession?: boolean,
}
/** Who could see what, worked out with the same rules as the service. */
export function permissionPreview({ me, rule, privacy, visibility, names, privateSession }: PermissionQuery) {
  const owner = { ...emptyGraph(), id: me.id, visibility, suspended: false,
    followers: [...me.followers, 'friend', 'follower'], following: [...me.following, 'friend'],
    blocked: me.blocked.map(b => b.id) }
  const viewers: { id?: string, label: string }[] = [
    { id: 'friend', label: 'Amigo' }, { id: 'follower', label: 'Seguidor' },
    { id: 'member', label: 'Con cuenta' }, { label: 'Invitado' },
  ]
  const policies = rule ? [rule] : privacy ? signals.map(s => privacy[s]) : []
  const ids = new Set(policies.filter(p => p.audience === 'selected').flatMap(p => p.selected))
  for (const id of ids) {
    const handle = names[id] || me.audienceNames?.[id]
    if (handle) viewers.push({ id, label: '@' + handle })
  }
  return {
    headers: rule ? ['Perfil', 'Enlace', 'Seguir', 'Copia'] : ['En línea', 'Ahora', 'Última'],
    rows: viewers.map(({ id, label }) => {
      const open = rule && permits(owner, id, rule)
      const access = rule ? [!!open && rule.listed, !!open, !!open && !!id && rule.follow, canCopy(owner, id, rule)] :
        signals.map(s => !!privacy && !privateSession && permits(owner, id, privacy[s]))
      return { id, label, access }
    }),
    hint: privateSession && privacy ? 'Durante la sesión privada nadie ve tu actividad.' :
      rule ? 'Perfil indica si la lista aparece en tu perfil. El enlace nunca permite saltarse tus permisos.' :
        'Si eliges personas concretas, revisa su fila. Los ejemplos generales no incluyen a nadie de tu selección.',
  }
}
