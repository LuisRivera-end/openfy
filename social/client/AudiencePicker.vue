<script setup lang="ts">
import { ref, computed } from 'vue'
import { Search, X, Check } from '@lucide/vue'
import type { Policy, VisibleProfile } from '../shared/policy'
import type { SocialController } from './controller'
import { errorMessage } from './host'
const props = defineProps<{ label: string, client: SocialController, modelValue: Policy, playlist?: boolean }>()
const emit = defineEmits<{ 'update:modelValue': [value: Policy], identified: [id: string, handle: string] }>()
const picker = computed({
  get: () => props.modelValue.audience,
  set: audience => emit('update:modelValue', { ...props.modelValue, audience }),
})
const search = ref('')
const matches = ref<VisibleProfile[]>([])
const known = ref<Record<string, string>>({})
async function find() {
  try {
    matches.value = await props.client.request('people', search.value.trim() ? { query: search.value } : { group: 'followers' })
    for (const p of matches.value) known.value[p.id] = '@' + p.handle
  } catch (e) { props.client.state.error = errorMessage(e) }
}
function toggle(id: string) {
  const set = new Set(props.modelValue.selected)
  if (set.has(id)) set.delete(id)
  else {
    const person = matches.value.find(p => p.id === id)
    if (person) emit('identified', id, person.handle)
    set.add(id)
  }
  emit('update:modelValue', { ...props.modelValue, selected: [...set] })
}
</script>
<template>
  <div>
    <label class="of-line">
      <span>{{ label }}</span>
      <select v-model="picker" :aria-label="label">
        <option value="everyone">Todos, incluidos invitados</option>
        <option value="members">Personas con cuenta</option>
        <option value="followers">Seguidores</option>
        <option value="friends">Amigos</option>
        <option value="selected">Personas elegidas</option>
        <option value="onlyMe">{{ playlist ? 'Solo yo' : 'Nadie' }}</option>
      </select>
    </label>
    <div v-if="picker === 'selected'" class="of-picker">
      <div class="of-actions">
        <button v-for="id of modelValue.selected" :key="id" type="button" class="of-chip" @click="toggle(id)">{{ known[id] || (client.state.me?.audienceNames?.[id] ? '@' + client.state.me.audienceNames[id] : 'Cuenta no disponible') }} <X :size="14"/></button>
      </div>
      <div class="of-actions">
        <input v-model="search" placeholder="Buscar entre personas" aria-label="Elegir personas" @keydown.enter.prevent="find">
        <button type="button" class="of-icon" aria-label="Buscar personas" @click="find"><Search :size="18"/></button>
      </div>
      <button v-for="p in matches" :key="p.id" class="of-line" type="button" @click="toggle(p.id)">
        {{ p.name }} · @{{ p.handle }} <Check v-if="modelValue.selected.includes(p.id)" :size="18"/>
      </button>
    </div>
  </div>
</template>
