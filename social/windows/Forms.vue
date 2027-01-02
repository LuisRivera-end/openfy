<script setup lang="ts">
import { onBeforeUnmount, onMounted, ref } from 'vue'
import { X, Search, Radio } from '@lucide/vue'
import type { SocialController } from '../client/controller'
import AuthPanel from '../client/AuthPanel.vue'
import CollectionPanel from '../client/CollectionPanel.vue'
import NearPanel from '../client/NearPanel.vue'
import SettingsPanel from '../client/SettingsPanel.vue'
import ModerationPanel from '../client/ModerationPanel.vue'
import SocialDialog from '../client/SocialDialog.vue'
import '../client/social.css'
import '../client/profile.css'
import '../client/friends-drawer.css'
const { client: c, route, list } = defineProps<{ client: SocialController, route: string, list: string, windows: boolean }>()
const emit = defineEmits<{ go: [command: string, value?: string] }>()
const s = c.state
const drawer = route === 'auth' || route === 'near'
const report = ref<{ owner: string, id: string }>()
const reason = ref('')
function back() { emit('go', 'back') }
function sendReport() {
  void c.run(async () => {
    await c.request('report', { owner: report.value?.owner, id: report.value?.id, kind: 'playlist', reason: reason.value })
    report.value = undefined
    s.notice = 'Denuncia enviada a revisión.'
  })
}
function escape(e: KeyboardEvent) {
  if (e.key === 'Escape' && !e.defaultPrevented && !document.querySelector('dialog[open]')) {
    if (report.value) report.value = undefined
    else back()
  }
}
onMounted(() => document.addEventListener('keydown', escape))
onBeforeUnmount(() => document.removeEventListener('keydown', escape))
</script>
<template>
  <main class="of-social of-native" :class="{ 'of-windows': windows, 'of-mac': c.host.platform === 'Mac' && !drawer && route !== 'share', 'of-overlay': !windows && route === 'share', 'of-drawer': drawer, 'of-publication': route === 'playlist', 'of-profile': route === 'share' }">
    <header v-if="route !== 'share'" class="of-head">
      <button class="of-title" @click="emit('go', 'friends')">Amigos</button>
      <div v-if="!s.busy" class="of-actions">
        <button class="of-icon" aria-label="Buscar personas" @click="emit('go','search')"><Search :size="20"/></button>
        <button v-if="s.me" class="of-icon" aria-label="Conectar cerca" @click="emit('go','near')"><Radio :size="20"/></button>
        <button v-if="s.me" class="of-chip" @click="emit('go','mine')">Mi perfil</button>
      </div>
      <button class="of-icon of-dismiss" aria-label="Cerrar Amigos" @click="c.host.close?.()"><X :size="19"/></button>
    </header>
    <div v-if="s.lost" role="status" class="of-message">Reconectando con Amigos…</div>
    <div v-if="s.error && route !== 'share'" role="alert" class="of-message of-error">{{ s.error }}<button class="of-icon" aria-label="Cerrar aviso" @click="s.error = ''"><X :size="16"/></button></div>
    <div v-if="s.notice && route !== 'share'" role="status" class="of-message">{{ s.notice }}</div>
    <div v-if="s.busy" class="of-progress" role="status" aria-label="Actualizando"/>
    <AuthPanel v-if="route === 'auth'" :client="c" @done="emit('go',s.locked ? 'backup' : 'mine')" @back="back"/>
    <NearPanel v-else-if="route === 'near'" :client="c" @open="emit('go','profile',$event)" @back="back"/>
    <SettingsPanel v-else-if="s.me && (route === 'edit' || route === 'account' || route === 'privacy' || route === 'backup')"
      :start="route" :client="c" @back="back" @saved="emit('go','mine')" @signout="emit('go','friends')"/>
    <ModerationPanel v-else-if="route === 'moderation' && s.me?.moderator" :client="c" @back="back"/>
    <CollectionPanel v-else-if="route === 'playlist' || route === 'collection'" :client="c" :list="route === 'playlist' ? list : undefined"
      :source="route === 'collection' ? list : undefined" @open="emit('go','playlist',$event)" @back="back" @auth="emit('go','auth')" @report="report = $event"/>
    <SocialDialog v-if="route === 'share' && s.me" title="Compartir playlist" size="collection" @close="back">
      <div class="of-collection-scroll">
        <div v-if="s.error" role="alert" class="of-message of-error">{{ s.error }}</div>
        <div v-if="s.notice" role="status" class="of-message">{{ s.notice }}</div>
        <CollectionPanel :client="c" modal @open="emit('go','playlist',$event)" @back="back" @auth="emit('go','auth')" @report="report = $event"/>
      </div>
    </SocialDialog>
    <SocialDialog v-if="report" title="Denunciar contenido" @close="report = undefined">
      <form class="of-stack" @submit.prevent="sendReport">
        <label>¿Qué ocurre?<textarea v-model.trim="reason" rows="4" maxlength="400" minlength="3" required/></label>
        <button class="of-primary" :disabled="s.busy">Enviar denuncia</button>
      </form>
    </SocialDialog>
  </main>
</template>
<style>
/* Android keeps the native profile behind this transparent page. */
html.of-clear,html.of-clear body {background:none}
.of-social.of-overlay.of-profile {background:none;min-height:0}
/* The floating player stays above the page: a dialog dims all of it and its content ends before the player. */
.of-social.of-mac {padding-bottom:118px}
.of-social.of-mac .of-dialog[open] {padding-bottom:106px}
/* The native overlay owns the scrim. Measure natural height so the WebView only covers the sheet. */
.of-windows.of-profile .of-dialog[open]:has(.of-sheet-collection) {
  padding:0;align-items:flex-start;background:var(--of-surface)
}
.of-windows.of-profile .of-sheet.of-sheet-collection {max-height:var(--sheet-limit,740px);border-radius:20px;box-shadow:none}
@media (min-width:480px) {
  .of-windows.of-profile .of-sheet-collection .of-collection-scroll {padding:16px 20px 20px}
}
</style>
