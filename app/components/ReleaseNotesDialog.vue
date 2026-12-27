<script setup lang="ts">
const releaseLabel = useReleaseLabel()
const { t, locale } = useI18n()
const notes = useReleaseNotesStore()
const format = computed(() => new Intl.DateTimeFormat(locale.value, { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' }))
function date(value: string) {
  const parsed = new Date(`${value}T00:00:00Z`)
  return Number.isNaN(parsed.getTime()) ? value : format.value.format(parsed)
}
</script>

<template>
  <AppDialog :open="notes.open" :title="t('releaseNotes.title')" class="release-notes-dialog" @close="notes.close">
    <p v-if="notes.since" class="muted">{{ t('releaseNotes.sinceVersion', { version: notes.since }) }}</p>
    <div class="release-notes-body">
      <section v-for="release in notes.shown" :key="release.version" class="release-notes-section">
        <h3>{{ t('releaseNotes.versionHeading', { version: releaseLabel(release.version) }) }} <span>· {{ date(release.date) }}</span></h3>
        <p v-if="release.summary">{{ release.summary }}</p>
        <ul>
          <li v-for="(item, index) in release.items" :key="index"><span class="release-tag" :data-type="item.type">{{ t(`releaseNotes.labels.${item.type}`) }}</span><span>{{ item.text }}</span></li>
        </ul>
      </section>
    </div>
    <button class="button primary release-notes-done" @click="notes.close">{{ t('releaseNotes.done') }}</button>
  </AppDialog>
</template>
