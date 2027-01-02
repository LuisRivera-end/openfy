<script setup lang="ts">
import { LogOut } from '@lucide/vue'
import SocialDialog from './SocialDialog.vue'
import type { SocialController } from './controller'
const props = defineProps<{ client: SocialController }>()
const emit = defineEmits<{ close: [] }>()
const s = props.client.state
async function leave() {
  await props.client.run(() => props.client.logout())
  emit('close')
}
</script>
<template>
  <SocialDialog title="¿Cerrar sesión?" :locked="s.busy" @close="emit('close')">
    <!-- Keep this text in step with ConfirmSignOutAsync in MainWindow.Profile.cs. -->
    <p>Tu música y tus descargas seguirán en este dispositivo. Para volver a usar tu cuenta tendrás que iniciar sesión.</p>
    <div class="of-actions of-confirm">
      <button type="button" class="of-chip" :disabled="s.busy" @click="emit('close')">Cancelar</button>
      <button type="button" class="of-outline of-signout of-solid" :disabled="s.busy" @click="leave"><LogOut :size="17"/> Cerrar sesión</button>
    </div>
  </SocialDialog>
</template>
