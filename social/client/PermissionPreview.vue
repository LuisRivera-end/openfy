<script setup lang="ts">
import { computed } from 'vue'
import { Check, Minus, Eye } from '@lucide/vue'
import { canCopy, emptyGraph, permits, signals, type ListPolicy, type Privacy, type SelfProfile, type Visibility } from '../shared/policy'
const props = defineProps<{
  me: SelfProfile, visibility: Visibility, rule?: ListPolicy, privacy?: Privacy,
  names: Record<string, string>, privateSession?: boolean,
}>()
const headers = computed(() => props.rule ? ['Perfil','Enlace','Seguir','Copia'] : ['En línea','Ahora','Última'])
const rows = computed(() => {
  const { me, rule, privacy, visibility } = props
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
    const handle = props.names[id] || me.audienceNames?.[id]
    if (handle) viewers.push({ id, label: '@' + handle })
  }
  return viewers.map(({ id, label }) => {
    const open = rule && permits(owner, id, rule)
    const access = rule ? [open && rule.listed, open, open && !!id && rule.follow, canCopy(owner, id, rule)] :
      signals.map(s => !!privacy && !props.privateSession && permits(owner, id, privacy[s]))
    return { id, label, access }
  })
})
</script>
<template>
  <details class="of-access">
    <summary><Eye :size="16"/> Vista previa de los permisos</summary>
    <table>
      <thead><tr><th scope="col">Visitante</th><th v-for="label of headers" :key="label" scope="col">{{ label }}</th></tr></thead>
      <tbody>
        <tr v-for="row of rows" :key="row.id || 'guest'">
          <th scope="row">{{ row.label }}</th>
          <td v-for="(allowed, i) of row.access" :key="i">
            <span role="img" :aria-label="allowed ? 'Sí' : 'No'">
              <Check v-if="allowed" :size="16" aria-hidden="true"/><Minus v-else :size="15" aria-hidden="true"/>
            </span>
          </td>
        </tr>
      </tbody>
    </table>
    <p v-if="privateSession && privacy" class="of-hint">Durante la sesión privada nadie ve tu actividad.</p>
    <p v-else class="of-hint">{{ rule ? 'Perfil indica si la lista aparece en tu perfil. El enlace nunca permite saltarse tus permisos.' : 'Si eliges personas concretas, revisa su fila. Los ejemplos generales no incluyen a nadie de tu selección.' }}</p>
  </details>
</template>
