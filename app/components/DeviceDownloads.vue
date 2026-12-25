<script setup lang="ts">
import { formatBytes } from '../../shared/utils/media'
import { describePlayback } from '../../shared/utils/playback'
import type { DownloadRecord } from '../../shared/types/music'
const { t, tp } = useI18n()
const downloads = useDownloadsStore()
const library = useLibraryStore()
const player = usePlayerStore()
const records = computed(() => Object.values(downloads.records).sort((a, b) => b.updatedAt - a.updatedAt))
function entry(record: DownloadRecord) { return record.entry || library.collectionMap.get(record.trackId)?.entry }
function description(record: DownloadRecord) { return library.collectionMap.get(record.trackId) || describePlayback(entry(record), library.trackMap) }
function state(record: DownloadRecord) {
  return record.state === 'ready' ? t('downloads.availableOffline') : record.state === 'preparing' ? downloads.preparationLabel(record)
    : record.state === 'queued' ? t('downloads.queued') : record.state === 'downloading' ? t('downloads.downloadingDevice', { progress: Math.round(record.bytes / Math.max(1, record.total) * 100) }) : record.error
}
/** Removing a finished download asks first: the file only comes back with a connection. Cancelling a transfer does not. */
const removing = ref<DownloadRecord | null>(null)
const confirmingAll = ref(false)
const hasCollections = computed(() => Object.values(downloads.collections).some(target => target.enabled))
async function confirmRemoveAll() {
  confirmingAll.value = false
  try { await downloads.removeAll() }
  catch { useAlertsStore().notify('error', t('downloads.removeAllFailed')) }
}
const shownRemoving = ref<DownloadRecord | null>(null)
// Retain the last confirmation content during the mobile sheet exit animation.
watch(removing, record => { if (record) shownRemoving.value = record }, { immediate: true })
function remove(record: DownloadRecord) { if (record.state === 'ready') removing.value = record; else void downloads.remove(record.trackId) }
function confirmRemove() { if (removing.value) void downloads.remove(removing.value.trackId); removing.value = null }
function play() { player.playEntries(records.value.filter(record => record.state === 'ready').flatMap(record => entry(record) || [])) }
</script>

<template>
  <div class="page-heading"><div><p class="greeting">{{ t('downloads.pageSubtitle') }}</p><h1>{{ t('downloads.pageTitle') }}</h1><p class="muted">{{ t('downloads.pageHint') }}</p></div><OIcon name="download" :size="44" /></div>
  <div class="storage-panel glass"><div><h3>{{ tp('downloads.downloadedSongs', downloads.readyIds.size) }}</h3><p>{{ t('downloads.usedSpace', { used: formatBytes(downloads.usage) }) }}<span v-if="downloads.quota"> · {{ t('downloads.estimatedQuota', { quota: formatBytes(downloads.quota) }) }}</span></p><p class="storage-persistence">{{ downloads.persistent ? t('downloads.spaceProtected') : t('downloads.spaceEvictable') }}</p></div><progress :value="downloads.usage" :max="downloads.quota || 1" :aria-label="t('downloads.usedSpaceLabel')" /></div>
  <div v-if="records.length || hasCollections" class="download-actions">
    <button v-if="downloads.readyIds.size" class="button primary" :disabled="downloads.clearing" @click="play"><OIcon name="play" :size="18" />{{ t('downloads.listenDownloads') }}</button>
    <button class="button subtle" :disabled="downloads.clearing" @click="confirmingAll = true"><OIcon name="trash" :size="18" />{{ t('downloads.removeAll') }}</button>
  </div>
  <section v-if="hasCollections" class="settings-panel offline-collections">
    <h2>{{ t('downloads.keptDownloaded') }}</h2>
    <div v-for="target in Object.values(downloads.collections).filter(target => target.enabled)" :key="target.key" class="setting-row">
      <div><strong>{{ target.title }}</strong><p>{{ t('downloads.collectionProgress', { completed: downloads.progress(target.key).completed, total: tp('counts.song', downloads.progress(target.key).total) }) }}</p></div>
      <button class="button subtle" @click="downloads.toggleCollection(target.kind, target.id)">{{ t('downloads.stopUpdating') }}</button>
    </div>
  </section>
  <div v-if="!records.length" class="empty-state"><OIcon name="download" :size="48" /><h2>{{ t('downloads.emptyHeadline') }}</h2><p>{{ t('downloads.emptyHint') }}</p><NuxtLink class="button primary" to="/library">{{ t('downloads.browseLibrary') }}</NuxtLink></div>
  <div v-for="record in records" :key="record.trackId" class="download-row">
    <AlbumCover :src="record.artwork || description(record)?.artwork" />
    <div class="download-copy"><strong>{{ description(record)?.title || t('downloads.savedSong') }}</strong><span role="status">{{ state(record) }}</span><progress v-if="record.state === 'downloading'" :value="record.bytes" :max="record.total" :aria-label="t('downloads.downloadProgressLabel')" /></div>
    <span class="download-size">{{ formatBytes(record.total) }}</span>
    <button v-if="record.state === 'error'" class="icon-button" :disabled="!library.connected" :aria-label="t('downloads.retryDownload', { title: description(record)?.title || '' })" @click="downloads.retry(record.trackId)"><OIcon name="refresh" /></button>
    <button class="icon-button" :aria-label="['preparing', 'queued', 'downloading'].includes(record.state) ? t('downloads.cancelDownload') : t('downloads.removeFromDevice')" @click="remove(record)"><OIcon :name="['preparing', 'queued', 'downloading'].includes(record.state) ? 'close' : 'trash'" :size="19" /></button>
  </div>
  <AppDialog :open="!!removing" :title="t('downloads.removeDialogTitle')" @close="removing = null"><p class="muted">{{ t('downloads.removeDialogBody', { title: shownRemoving && (description(shownRemoving)?.title || t('downloads.thisSong')) || '' }) }}</p><div class="dialog-actions"><button class="button subtle" @click="removing = null">{{ t('common.cancel') }}</button><button class="button danger" @click="confirmRemove">{{ t('downloads.removeDialogTitle') }}</button></div></AppDialog>
  <AppDialog :open="confirmingAll" :title="t('downloads.removeAll')" @close="confirmingAll = false">
    <p class="muted">{{ t('downloads.removeAllDevice') }} {{ t('downloads.removeAllPending') }}</p>
    <div class="dialog-actions">
      <button class="button subtle" @click="confirmingAll = false">{{ t('common.cancel') }}</button>
      <button class="button danger" :disabled="downloads.clearing" @click="confirmRemoveAll">{{ t('common.delete') }}</button>
    </div>
  </AppDialog>
</template>

<style scoped>
.download-actions { display: flex; flex-wrap: wrap; gap: 10px; }
.offline-collections .setting-row { flex-wrap: wrap; }
.offline-collections .setting-row > div { flex: 1 1 220px; min-width: 0; }
</style>
