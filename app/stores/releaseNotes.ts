import { defineStore } from 'pinia'
import notes from '../../shared/release-notes.json'
import { historyIntroFor, introFor, parseReleaseVersion, releasesSince, type ReleaseNote } from '../../shared/utils/release-notes'

const SEEN_KEY = 'openfy-release-seen'

/** Per-device "Novedades": the notes of every version installed since this browser last closed the dialog. */
export const useReleaseNotesStore = defineStore('releaseNotes', () => {
  const version = useRuntimeConfig().public.release.version
  const releases = notes.releases as ReleaseNote[]
  const shown = ref<ReleaseNote[]>([])
  const since = ref<string | null>(null)
  const open = ref(false)
  const intro = ref<string | null>(null)
  function seen() { try { return localStorage.getItem(SEEN_KEY) } catch { return null } }
  function remember() { try { localStorage.setItem(SEEN_KEY, version) } catch {} }
  function initialize() {
    if (!import.meta.client || open.value || intro.value) return
    const last = seen()
    const pending = releasesSince(releases, last, version)
    if (!pending.length) { if (last !== version) remember(); return }
    shown.value = pending
    since.value = pending.length > 1 && parseReleaseVersion(last) ? last : null
    intro.value = introFor(releases, last, version)
    open.value = true
  }
  function history() {
    shown.value = releases.filter(release => releasesSince([release], '0.0.0', version).length)
    since.value = null
    // Ajustes → Novedades replays the intro only while the running version is the one that declares it (0.9.0).
    intro.value = historyIntroFor(releases, version)
    open.value = true
  }
  function finishIntro() {
    intro.value = null
  }
  function close() {
    if (!open.value) return
    intro.value = null
    open.value = false
    remember()
  }
  return { shown, since, open, intro, initialize, history, finishIntro, close }
})
