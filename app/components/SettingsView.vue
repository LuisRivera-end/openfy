<script setup lang="ts">
const releaseLabel = useReleaseLabel()
import type { BigPictureStyle } from '../../shared/utils/kinetic'
import type { MixArrangement } from '../../shared/utils/mix-scene'
import type { TransparencyMode } from '../stores/appearance'
import type { LocalePreference } from '../../shared/types/locale'
import { MANUAL_PRESET_ID } from '../../shared/utils/equalizer'

type SettingsSubpage =
  | ''
  | 'personalization'
  | 'library'
  | 'spotify-import'
  | 'playback'
  | 'equalizer'
  | 'transitions'
  | 'shortcuts'
  | 'android'
  | 'windows-app'
  | 'diagnostics'
  | 'report'
  | 'suggest'

type PersonalizationTab = 'theme' | 'logo' | 'font' | 'language'

const VALID_SUBPAGES = new Set<string>([
  '',
  'personalization',
  'library',
  'spotify-import',
  'playback',
  'equalizer',
  'transitions',
  'shortcuts',
  'android',
  'windows-app',
  'diagnostics',
  'report',
  'suggest',
])

const PERSONALIZATION_TABS: readonly PersonalizationTab[] = ['theme', 'logo', 'font', 'language']

const props = withDefaults(defineProps<{ subpage?: string }>(), { subpage: '' })

const route = useRoute()
const router = useRouter()
const { t, tp, preference: localePreference, options: localeOptions, setLocale } = useI18n()
const release = useRuntimeConfig().public.release
const library = useLibraryStore()
const player = usePlayerStore()
const downloads = useDownloadsStore()
const updates = useUpdatesStore()
const releaseNotes = useReleaseNotesStore()
const appearance = useAppearanceStore()
const effects = useAudioEffectsStore()
const importOpen = useState('importOpen', () => false)

/** A precise pointer stands for a keyboard; phones and tablets do not get the shortcut list. */
const finePointer = useMediaQuery('(hover: hover) and (pointer: fine)')

/** Local network pairing and device management are only exposed on loopback origins. */
const isLoopback = computed(() =>
  import.meta.client && ['127.0.0.1', 'localhost', '[::1]', '::1'].includes(window.location.hostname.toLowerCase()),
)

const currentSubpage = computed<SettingsSubpage>(() => {
  const value = props.subpage || ''
  return VALID_SUBPAGES.has(value) ? (value as SettingsSubpage) : ''
})

watch(
  [() => props.subpage || '', () => route.hash, finePointer, isLoopback],
  ([rawSubpage, hash, hasFinePointer, loopback]) => {
    if (!import.meta.client) return
    if (rawSubpage === '' && hash === '#ecualizador') {
      void navigateTo('/settings/equalizer', { replace: true })
      return
    }
    if (!VALID_SUBPAGES.has(rawSubpage) || (rawSubpage === 'shortcuts' && !hasFinePointer) || (rawSubpage === 'android' && !loopback)) {
      void navigateTo('/settings', { replace: true })
    }
  },
  { immediate: true },
)

const motion = computed({
  get: () => appearance.effects,
  set: (value: boolean) => { appearance.effects = value },
})

const preparing = computed(() => library.tracks.filter(track => track.conversion !== 'ready'))

const sessionFile = ref<HTMLInputElement>()
async function selectSession(event: Event) {
  const input = event.target as HTMLInputElement
  if (input.files?.[0]) await player.importSession(input.files[0])
  input.value = ''
}

const copying = ref(false)
let copyTimer: ReturnType<typeof setTimeout> | undefined
onBeforeUnmount(() => clearTimeout(copyTimer))

async function copyAddress() {
  try {
    await navigator.clipboard.writeText(location.origin)
    copying.value = true
    clearTimeout(copyTimer)
    copyTimer = setTimeout(() => { copying.value = false }, 1800)
  } catch {
    useAlertsStore().notify('warning', t('alerts.copyAddress'))
  }
}

async function resumeConversions() {
  if (player.playing) return
  try {
    await $fetch('/api/conversions', { method: 'POST' })
    await library.refresh()
  } catch (failure) {
    useAlertsStore().fail(failure, 'action', resumeConversions)
  }
}

const personalizationSummary = computed(() =>
  `${t(`settings.personalization.themes.${appearance.theme}.name`)} · ${t(`settings.personalization.modes.${appearance.themeMode}`)}`,
)

const librarySummary = computed(() =>
  preparing.value.length > 0
    ? tp('settings.hub.pendingCount', preparing.value.length)
    : (library.connected ? t('settings.hub.connectedStatus') : t('settings.hub.disconnectedStatus')),
)

const librarySummaryAccent = computed(() => library.connected && !preparing.value.length)

const equalizerSummary = computed(() => {
  if (!effects.enabled) return t('settings.equalizer.off')
  if (effects.activePreset.id === MANUAL_PRESET_ID) return t('settings.equalizer.manual')
  const key = `settings.equalizer.presets.${effects.activePreset.id}`
  const label = t(key)
  return label === key ? (effects.activePreset.name || t('settings.equalizer.manual')) : label
})

const transitionsSummary = computed(() => {
  if (effects.transitionMode === 'off') return t('settings.equalizer.transitions.off')
  const modeLabel = effects.transitionMode === 'automix'
    ? t('settings.equalizer.transitions.automix')
    : t('settings.equalizer.transitions.crossfade')
  const detail = effects.smartDuration
    ? t('settings.equalizer.transitions.autoShort')
    : t('settings.equalizer.transitions.crossfadeSeconds', { value: effects.crossfadeSeconds })
  return `${modeLabel} · ${detail}`
})

interface HubItem {
  to: string
  icon: string
  title: string
  subtitle: string
  summary?: string
  summaryAccent?: boolean
}

const hubItems = computed<HubItem[]>(() => {
  const items: HubItem[] = [
    {
      to: '/settings/personalization',
      icon: 'palette',
      title: t('settings.personalization.title'),
      subtitle: t('settings.hub.personalizationDesc'),
      summary: personalizationSummary.value,
    },
    {
      to: '/settings/library',
      icon: 'music',
      title: t('settings.library.title'),
      subtitle: t('settings.hub.libraryDesc'),
      summary: librarySummary.value,
      summaryAccent: librarySummaryAccent.value,
    },
    {
      to: '/settings/spotify-import',
      icon: 'fileMusic',
      title: t('spotifyImport.title'),
      subtitle: t('spotifyImport.entry.desc'),
    },
    {
      to: '/settings/playback',
      icon: 'monitorPlay',
      title: t('settings.playbackAndAppearance.title'),
      subtitle: t('settings.hub.playbackDesc'),
    },
    {
      to: '/settings/equalizer',
      icon: 'sliders',
      title: t('settings.equalizer.title'),
      subtitle: t('settings.equalizer.description'),
      summary: equalizerSummary.value,
      summaryAccent: effects.enabled,
    },
    {
      to: '/settings/transitions',
      icon: 'waveform',
      title: t('settings.hub.transitionsTitle'),
      subtitle: t('settings.hub.transitionsDesc'),
      summary: transitionsSummary.value,
      summaryAccent: effects.transitionMode !== 'off',
    },
  ]
  if (finePointer.value) {
    items.push({
      to: '/settings/shortcuts',
      icon: 'keyboard',
      title: t('shortcuts.title'),
      subtitle: t('settings.hub.shortcutsDesc'),
    })
  }
  if (isLoopback.value) {
    items.push({
      to: '/settings/android',
      icon: 'refresh',
      title: t('lanSync.title'),
      subtitle: t('lanSync.sectionDesc'),
    })
  }
  items.push(
    {
      to: '/settings/windows-app',
      icon: 'monitor',
      title: t('settings.windowsApp.title'),
      subtitle: t('settings.hub.windowsAppDesc'),
    },
    {
      to: '/settings/diagnostics',
      icon: 'hardDrive',
      title: t('settings.diagnostics.title'),
      subtitle: t('settings.hub.diagnosticsDesc'),
    },
  )
  return items
})

const contactItems = computed<HubItem[]>(() => [
  { to: '/settings/report', icon: 'mail', title: t('settings.contact.reportTitle'), subtitle: t('settings.contact.reportDescription') },
  { to: '/settings/suggest', icon: 'lightbulb', title: t('settings.contact.ideaTitle'), subtitle: t('settings.contact.ideaDescription') },
])

const subpageTitle = computed(() => ({
  '': t('settings.title'),
  personalization: t('settings.personalization.title'),
  library: t('settings.library.title'),
  'spotify-import': t('spotifyImport.title'),
  playback: t('settings.playbackAndAppearance.title'),
  equalizer: t('settings.equalizer.title'),
  transitions: t('settings.hub.transitionsTitle'),
  shortcuts: t('shortcuts.title'),
  android: t('lanSync.title'),
  'windows-app': t('settings.windowsApp.title'),
  diagnostics: t('settings.diagnostics.title'),
  report: t('settings.contact.reportTitle'),
  suggest: t('settings.contact.ideaTitle'),
})[currentSubpage.value])

const activeTab = computed<PersonalizationTab>(() => {
  const raw = Array.isArray(route.query.tab) ? route.query.tab[0] : route.query.tab
  return PERSONALIZATION_TABS.includes(raw as PersonalizationTab) ? (raw as PersonalizationTab) : 'theme'
})

const personalizationTabs = computed<{ id: PersonalizationTab; label: string }[]>(() => [
  { id: 'theme', label: t('settings.personalization.tabs.theme') },
  { id: 'logo', label: t('settings.personalization.tabs.logo') },
  { id: 'font', label: t('settings.personalization.tabs.font') },
  { id: 'language', label: t('settings.personalization.tabs.language') },
])

const languageChoices = computed(() =>
  localeOptions.map(option => ({ value: option.id, label: t(option.labelKey) })),
)

const queuePositionChoices = computed(() => [
  { value: 'end', label: t('settings.playbackAndAppearance.queuePositionEnd') },
  { value: 'next', label: t('settings.playbackAndAppearance.queuePositionNext') },
])

const scenesSettings = ref<HTMLElement>()
async function selectPictureStyle(value: string) {
  appearance.bigPictureStyle = value as BigPictureStyle
  if (value !== 'scenes') return
  await nextTick()
  const editor = scenesSettings.value
  if (editor && editor.getBoundingClientRect().top > window.innerHeight * .35) {
    editor.scrollIntoView({ block: 'start', behavior: appearance.effectiveMotionUi ? 'smooth' : 'instant' })
  }
}
const bigPictureStyleChoices = computed(() => [
  { value: 'classic', label: t('settings.playbackAndAppearance.bigPictureStyleClassic') },
  { value: 'scenes', label: t('settings.playbackAndAppearance.bigPictureStyleScenes') },
])

const mixLayoutChoices = computed(() => [
  { value: 'pair', label: t('settings.playbackAndAppearance.mixLayoutPair') },
  { value: 'diagonal', label: t('settings.playbackAndAppearance.mixLayoutDiagonal') },
  { value: 'stacked', label: t('settings.playbackAndAppearance.mixLayoutStacked') },
])

const transparencyChoices = computed(() => [
  { value: 'default', label: t('settings.playbackAndAppearance.transparencyDefault') },
  { value: 'on', label: t('settings.playbackAndAppearance.transparencyOn') },
  { value: 'off', label: t('settings.playbackAndAppearance.transparencyOff') },
])

function selectTab(tab: PersonalizationTab) {
  const raw = Array.isArray(route.query.tab) ? route.query.tab[0] : route.query.tab
  if (tab === activeTab.value && (raw === tab || (tab === 'theme' && !raw))) return
  void router.replace({ path: '/settings/personalization', query: { ...route.query, tab } })
}

function moveTab(event: KeyboardEvent) {
  // Modified arrows are app shortcuts (previous/next, seek, Back/Forward).
  if (!['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(event.key) || event.ctrlKey || event.altKey || event.shiftKey || event.metaKey) return
  event.preventDefault()
  const index = PERSONALIZATION_TABS.indexOf(activeTab.value)
  const next = event.key === 'Home' ? 0 : event.key === 'End' ? PERSONALIZATION_TABS.length - 1 : (index + (event.key === 'ArrowRight' ? 1 : -1) + PERSONALIZATION_TABS.length) % PERSONALIZATION_TABS.length
  const tab = PERSONALIZATION_TABS[next]!
  selectTab(tab)
  document.getElementById(`personalization-tab-${tab}`)?.focus()
}
</script>

<template>
  <template v-if="currentSubpage === ''">
    <div class="page-heading">
      <div>
        <p class="greeting">{{ t('settings.greeting') }}</p>
        <h1>{{ t('settings.title') }}</h1>
        <p class="settings-version">Openfy {{ releaseLabel() }} · {{ release.build }}</p>
      </div>
    </div>

    <section class="settings-panel settings-updates-card">
      <h2>{{ t('settings.updates.title') }}</h2>
      <div class="setting-row">
        <div>
          <h3>Openfy {{ releaseLabel() }} · {{ release.build }}</h3>
          <p role="status">{{ updates.status }}</p>
        </div>
        <div class="setting-actions">
          <button type="button" class="button subtle" @click="releaseNotes.history">{{ t('settings.updates.releaseNotes') }}</button>
          <button type="button" class="button subtle" :disabled="updates.checking" @click="updates.check">{{ t('settings.updates.check') }}</button>
          <template v-if="updates.available">
            <button type="button" class="button primary" @click="updates.apply(true)">{{ t('settings.updates.applyAndRestart') }}</button>
            <button type="button" class="button subtle" @click="updates.postpone">{{ t('settings.updates.postpone') }}</button>
          </template>
        </div>
      </div>
    </section>

    <section class="settings-panel settings-hub-card">
      <nav class="settings-hub-nav" :aria-label="t('settings.title')">
        <NuxtLink v-for="item in hubItems" :key="item.to" :to="item.to" class="settings-category-row">
          <span class="settings-category-icon" aria-hidden="true">
            <OIcon :name="item.icon" :size="20" />
          </span>
          <span class="settings-category-copy">
            <strong>{{ item.title }}</strong>
            <span>{{ item.subtitle }}</span>
          </span>
          <span class="settings-category-meta">
            <span v-if="item.summary" class="settings-category-summary" :class="{ 'is-accent': item.summaryAccent }">{{ item.summary }}</span>
            <OIcon name="forward" class="entry-chevron" :size="18" />
          </span>
        </NuxtLink>
      </nav>
    </section>

    <section class="settings-panel settings-hub-card" aria-labelledby="contact-title">
      <h2 id="contact-title" class="settings-contact-title">{{ t('settings.contact.title') }}</h2>
      <nav class="settings-hub-nav" :aria-label="t('settings.contact.title')">
        <NuxtLink v-for="item in contactItems" :key="item.to" :to="item.to" class="settings-category-row">
          <span class="settings-category-icon" aria-hidden="true"><OIcon :name="item.icon" :size="20" /></span>
          <span class="settings-category-copy"><strong>{{ item.title }}</strong><span>{{ item.subtitle }}</span></span>
          <span class="settings-category-meta"><OIcon name="forward" class="entry-chevron" :size="18" /></span>
        </NuxtLink>
      </nav>
    </section>
  </template>

  <template v-else>
    <DetailBar
      class="settings-detail-bar"
      :title="subpageTitle"
      fallback="/settings"
      :labels="{ '/settings': t('settings.title') }"
    />
    <div class="page-heading settings-subpage-heading">
      <div>
        <h1>{{ subpageTitle }}</h1>
      </div>
    </div>

    <template v-if="currentSubpage === 'personalization'">
      <div class="filter-chips settings-personalization-tabs" role="tablist" :aria-label="t('settings.personalization.title')" @keydown="moveTab">
        <button
          v-for="tab in personalizationTabs"
          :id="`personalization-tab-${tab.id}`"
          :key="tab.id"
          type="button"
          role="tab"
          :aria-selected="activeTab === tab.id"
          :aria-controls="`personalization-panel-${tab.id}`"
          :tabindex="activeTab === tab.id ? 0 : -1"
          :class="{ chosen: activeTab === tab.id }"
          @click="selectTab(tab.id)"
        >
          {{ tab.label }}
        </button>
      </div>

      <ThemeLivePreview />

      <section v-if="activeTab === 'theme'" id="personalization-panel-theme" class="settings-panel" role="tabpanel" aria-labelledby="personalization-tab-theme">
        <p class="muted settings-card-intro">{{ t('settings.personalization.subtitle') }}</p>
        <ThemePicker />
      </section>

      <section v-else-if="activeTab === 'logo'" id="personalization-panel-logo" class="settings-panel" role="tabpanel" aria-labelledby="personalization-tab-logo">
        <LogoPicker />
      </section>

      <section v-else-if="activeTab === 'font'" id="personalization-panel-font" class="settings-panel" role="tabpanel" aria-labelledby="personalization-tab-font">
        <FontPicker />
      </section>

      <section v-else-if="activeTab === 'language'" id="personalization-panel-language" class="settings-panel" role="tabpanel" aria-labelledby="personalization-tab-language">
        <div class="setting-choice-block">
          <div class="setting-choice-copy">
            <h2 id="settings-language-title">{{ t('locale.title') }}</h2>
            <p id="settings-language-desc">{{ t('locale.description') }}</p>
          </div>
          <SettingsChoiceGroup
            :model-value="localePreference"
            :options="languageChoices"
            :aria-label="t('locale.title')"
            aria-describedby="settings-language-desc"
            test-id="language-choice"
            @update:model-value="setLocale($event as LocalePreference)"
          />
        </div>
      </section>

      <p class="personalization-credit">{{ t('settings.personalization.credit') }}</p>
    </template>

    <template v-else-if="currentSubpage === 'library'">
      <section class="settings-panel">
        <div class="setting-row">
          <div>
            <h3>{{ t('settings.library.pcConnection') }}</h3>
            <p>{{ library.connected ? t('settings.library.pcConnectedDesc') : t('settings.library.pcDisconnectedDesc') }}</p>
          </div>
          <button type="button" class="button subtle" @click="library.refresh"><OIcon name="refresh" :size="17" />{{ t('common.refresh') }}</button>
        </div>
        <div class="setting-row">
          <div>
            <h3>{{ t('settings.library.addMusic') }}</h3>
            <p>{{ t('settings.library.addMusicDesc') }}</p>
          </div>
          <button type="button" class="button subtle" :disabled="!library.connected" @click="importOpen = true">{{ t('common.import') }}</button>
        </div>
        <div class="setting-row">
          <div>
            <h3>{{ t('settings.library.libraryAddress') }}</h3>
            <p>{{ t('settings.library.libraryAddressDesc') }}</p>
          </div>
          <button type="button" class="button subtle" @click="copyAddress">{{ copying ? t('common.copied') : t('settings.library.copyAddress') }}</button>
        </div>
      </section>

      <section v-if="preparing.length" class="settings-panel">
        <div class="section-heading">
          <h2>{{ t('settings.conversions.title') }}</h2>
          <button type="button" class="button subtle" :disabled="!library.connected || player.playing" @click="resumeConversions">{{ t('settings.conversions.resumeRetry') }}</button>
        </div>
        <p v-if="library.conversionPaused" class="muted">{{ t('settings.conversions.pausedNote') }}</p>
        <div v-for="track in preparing" :key="track.id" class="conversion-row">
          <strong>{{ track.title }}</strong>
          <span>{{ track.conversion === 'failed' ? track.conversionError : track.conversion === 'running' ? t('settings.conversions.converting', { progress: track.conversionProgress }) : t('settings.conversions.waiting') }}</span>
        </div>
      </section>

      <section v-if="library.jobs.length" class="settings-panel">
        <h2>{{ t('settings.recentImports.title') }}</h2>
        <div v-for="job in library.jobs.slice(0, 20)" :key="job.id" class="conversion-row">
          <strong>{{ job.filename }}</strong>
          <span>{{ job.state === 'complete' ? t('import.status.complete') : job.state === 'duplicate' ? t('import.status.duplicate') : job.state === 'processing' ? t('import.status.processing') : job.error }}</span>
        </div>
      </section>
    </template>

    <ContactForm v-else-if="currentSubpage === 'report'" key="report" kind="bug" />
    <ContactForm v-else-if="currentSubpage === 'suggest'" key="suggest" kind="idea" />

    <SpotifyImportView v-else-if="currentSubpage === 'spotify-import'" />

    <template v-else-if="currentSubpage === 'playback'">
      <section class="settings-panel">
        <div class="setting-row setting-row-choice">
          <div class="setting-choice-copy">
            <h3 id="playback-queue-pos">{{ t('settings.playbackAndAppearance.queuePosition') }}</h3>
            <p id="playback-queue-pos-desc">{{ t('settings.playbackAndAppearance.queuePositionDesc') }}</p>
          </div>
          <SettingsChoiceGroup
            :model-value="player.queuePosition"
            :options="queuePositionChoices"
            :aria-label="t('settings.playbackAndAppearance.queuePosition')"
            aria-describedby="playback-queue-pos-desc"
            test-id="queue-position"
            @update:model-value="player.setQueuePosition($event === 'next' ? 'next' : 'end')"
          />
        </div>
        <div class="setting-row">
          <div>
            <h3>{{ t('settings.playbackAndAppearance.ambientMotion') }}</h3>
            <p>{{ t('settings.playbackAndAppearance.ambientMotionDesc') }}</p>
          </div>
          <label class="switch"><input v-model="motion" type="checkbox" switch :aria-label="t('settings.playbackAndAppearance.ambientMotionAria')"><span></span></label>
        </div>
        <div class="setting-row">
          <div>
            <h3>{{ t('settings.playbackAndAppearance.motionArt') }}</h3>
            <p>{{ t('settings.playbackAndAppearance.motionArtDesc') }}</p>
          </div>
          <label class="switch"><input v-model="appearance.motionArt" type="checkbox" switch :aria-label="t('settings.playbackAndAppearance.motionArtAria')"><span></span></label>
        </div>
        <div class="setting-row setting-row-choice">
          <div class="setting-choice-copy">
            <h3 id="playback-bp-style">{{ t('settings.playbackAndAppearance.bigPictureStyle') }}</h3>
            <p id="playback-bp-style-desc">{{ t('settings.playbackAndAppearance.bigPictureStyleDesc') }}</p>
          </div>
          <SettingsChoiceGroup
            :model-value="appearance.bigPictureStyle"
            :options="bigPictureStyleChoices"
            :aria-label="t('settings.playbackAndAppearance.bigPictureStyle')"
            aria-describedby="playback-bp-style-desc"
            test-id="big-picture-style"
            @update:model-value="selectPictureStyle"
          />
        </div>
        <div v-if="appearance.bigPictureStyle === 'scenes'" ref="scenesSettings" class="scenes-settings-block">
          <ScenesStudio />
        </div>
        <div class="setting-row setting-row-choice">
          <div class="setting-choice-copy">
            <h3 id="playback-mix-layout">{{ t('settings.playbackAndAppearance.mixLayout') }}</h3>
            <p id="playback-mix-layout-desc">{{ t('settings.playbackAndAppearance.mixLayoutDesc') }}</p>
          </div>
          <SettingsChoiceGroup
            :model-value="appearance.mixLayout"
            :options="mixLayoutChoices"
            :aria-label="t('settings.playbackAndAppearance.mixLayout')"
            aria-describedby="playback-mix-layout-desc"
            test-id="mix-layout"
            @update:model-value="appearance.mixLayout = $event as MixArrangement"
          />
        </div>
        <div class="setting-row">
          <div>
            <h3>{{ t('settings.playbackAndAppearance.uiMotion') }}</h3>
            <p>{{ t('settings.playbackAndAppearance.uiMotionDesc') }}</p>
          </div>
          <label class="switch"><input v-model="appearance.motionUi" type="checkbox" switch :aria-label="t('settings.playbackAndAppearance.uiMotionAria')"><span></span></label>
        </div>
        <div class="setting-row setting-row-choice">
          <div class="setting-choice-copy">
            <h3 id="playback-transparency">{{ t('settings.playbackAndAppearance.transparency') }}</h3>
            <p id="playback-transparency-desc">{{ t('settings.playbackAndAppearance.transparencyDesc') }}</p>
          </div>
          <SettingsChoiceGroup
            :model-value="appearance.transparency"
            :options="transparencyChoices"
            :aria-label="t('settings.playbackAndAppearance.transparency')"
            aria-describedby="playback-transparency-desc"
            test-id="transparency-choice"
            @update:model-value="appearance.transparency = $event as TransparencyMode"
          />
        </div>
      </section>

      <section class="settings-panel">
        <div class="setting-row">
          <div>
            <h3>{{ t('settings.playbackAndAppearance.deviceDownloads') }}</h3>
            <p>{{ downloads.persistent ? t('downloads.storagePersistent') : t('downloads.storageManaged') }}</p>
          </div>
          <NuxtLink class="button subtle" to="/downloads">{{ t('common.manage') }}</NuxtLink>
        </div>
      </section>
    </template>

    <EqualizerSettings v-else-if="currentSubpage === 'equalizer'" />

    <TransitionsSettings v-else-if="currentSubpage === 'transitions'" />

    <ShortcutGuide v-else-if="currentSubpage === 'shortcuts' && finePointer" />

    <AndroidSyncSettings v-else-if="currentSubpage === 'android' && isLoopback" />

    <section v-else-if="currentSubpage === 'windows-app'" class="settings-panel">
      <div class="setting-row">
        <div>
          <h3>{{ t('settings.windowsApp.desktopSession') }}</h3>
          <p>{{ t('settings.windowsApp.desktopSessionDesc') }}</p>
        </div>
        <div class="setting-actions">
          <button type="button" class="button subtle" @click="player.exportDesktopSession">{{ t('settings.windowsApp.exportSession') }}</button>
          <button type="button" class="button subtle" @click="sessionFile?.click()">{{ t('settings.windowsApp.importSession') }}</button>
        </div>
      </div>
      <input ref="sessionFile" type="file" hidden accept=".json,application/json" @change="selectSession">
    </section>

    <section v-else-if="currentSubpage === 'diagnostics'" class="settings-panel validation-panel">
      <p>{{ t('settings.diagnostics.p1') }}</p>
      <p>{{ t('settings.diagnostics.p2') }}</p>
      <button type="button" class="button subtle" @click="player.exportDiagnostics"><OIcon name="download" :size="18" />{{ t('settings.diagnostics.export') }}</button>
      <p class="small muted">{{ t('settings.diagnostics.footer', { version: releaseLabel(), offlineState: downloads.available ? t('settings.diagnostics.offlineReady') : t('settings.diagnostics.offlineProdOnly') }) }}</p>
    </section>
  </template>
</template>
