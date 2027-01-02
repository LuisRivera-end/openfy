<script setup lang="ts">
import { ref, onMounted } from 'vue'
import { ArrowLeft, Check, Flag, ShieldCheck } from '@lucide/vue'
import type { SocialController } from './controller'
import type { Report } from '../service/model'
import type { Frames } from './media'
import Portrait from './Portrait.vue'
const props = defineProps<{ client: SocialController }>()
const emit = defineEmits<{ back: [] }>()
const c = props.client, s = c.state
const items = ref<Report[]>([])
const item = ref<Report>()
const file = ref<Frames>()
const reason = ref(''), decision = ref('')
async function load() { items.value = await c.request('moderation') }
function select(r: Report) {
  void c.run(async () => {
    file.value = undefined
    reason.value = decision.value = ''
    item.value = r
    if (r.kind === 'banner' || r.kind === 'avatar') file.value = await c.request('moderation/evidence', { id: r.id })
  })
}
function resolve() {
  void c.run(async () => {
    await c.request('moderation/resolve', { id: item.value!.id, decision: decision.value, reason: reason.value })
    item.value = undefined
    file.value = undefined
    await load()
    s.notice = 'Decisión registrada.'
  })
}
onMounted(() => void c.run(load))
</script>
<template>
  <div class="of-form">
    <button class="of-link" @click="item ? item = undefined : emit('back')"><ArrowLeft :size="17"/> Volver</button>
    <h2>Revisiones pendientes</h2>
    <template v-if="!item">
      <p v-if="!items.length">No hay denuncias ni imágenes por revisar.</p>
      <button v-for="r of items" :key="r.id" class="of-row" @click="select(r)">
        <Flag v-if="!r.automatic" :size="19"/><ShieldCheck v-else :size="19"/>
        <span class="of-grow"><strong>{{ r.text }}</strong><small>{{ r.reason }}</small></span>
        <small>{{ r.priority === 2 ? 'Prioritaria' : new Date(r.created).toLocaleDateString('es-MX') }}</small>
      </button>
    </template>
    <form v-else class="of-stack" @submit.prevent="resolve">
      <h3>{{ item.text }}</h3><p>{{ item.reason }}</p>
      <Portrait v-if="file" :client="c" :owner="item.owner" :name="item.text" :preview="file" :banner="item.kind === 'banner'"/>
      <label>Decisión<select v-model="decision" required>
        <option value="" disabled>Selecciona una acción</option>
        <option v-if="item.automatic" value="approved">Aprobar recurso</option>
        <option v-else value="dismissed">Descartar denuncia</option>
        <option value="removed">Retirar contenido</option><option value="suspended">Suspender cuenta</option>
      </select></label>
      <label>Motivo<textarea v-model="reason" required maxlength="300" rows="3"/></label>
      <button class="of-primary" :disabled="s.busy"><Check :size="17"/> Confirmar decisión</button>
    </form>
  </div>
</template>
