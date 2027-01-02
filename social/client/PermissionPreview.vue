<script setup lang="ts">
import { computed } from 'vue'
import { Check, Minus, Eye } from '@lucide/vue'
import { permissionPreview, type PermissionQuery } from './permissions'
const props = defineProps<PermissionQuery>()
const view = computed(() => permissionPreview(props))
</script>
<template>
  <details class="of-access">
    <summary><Eye :size="16"/> Vista previa de los permisos</summary>
    <table>
      <thead><tr><th scope="col">Visitante</th><th v-for="label of view.headers" :key="label" scope="col">{{ label }}</th></tr></thead>
      <tbody>
        <tr v-for="row of view.rows" :key="row.id || 'guest'">
          <th scope="row">{{ row.label }}</th>
          <td v-for="(allowed, i) of row.access" :key="i">
            <span role="img" :aria-label="allowed ? 'Sí' : 'No'">
              <Check v-if="allowed" :size="16" aria-hidden="true"/><Minus v-else :size="15" aria-hidden="true"/>
            </span>
          </td>
        </tr>
      </tbody>
    </table>
    <p class="of-hint">{{ view.hint }}</p>
  </details>
</template>
