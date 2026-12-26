<script setup lang="ts">
import type { BigPictureStyle } from '../../shared/utils/kinetic'
import type { MixArrangement } from '../../shared/utils/mix-scene'
import type { TransparencyMode } from '../stores/appearance'
import type { LocalePreference } from '../../shared/types/locale'
import { BUG_REPORT_ADDRESS, bugReportUrl } from '../../shared/utils/bug-report'
import { MANUAL_PRESET_ID } from '../../shared/utils/equalizer'
import {
  SCENES_ATMOSPHERES,
  SCENES_BLEND_MODES,
  SCENES_BOX_INK,
  SCENES_COLOR_INTENSITIES,
  SCENES_COLOR_MODES,
  SCENES_COLOR_PRESETS,
  SCENES_COLOR_PRESET_SWATCHES,
  SCENES_HARMONIES,
  SCENES_HUD_STYLES,
  SCENES_LAYOUTS,
  SCENES_MOTION_SPEEDS,
  SCENES_MOTION_STYLES,
  SCENES_STUDIO_PRESETS,
  SCENES_TYPOGRAPHIES,
  SCENE_SWATCHES,
  WEB_SCENES,
  resolveScenesPalette,
  type SceneRgb,
  type WebSceneName,
} from '../lib/scenes-palette'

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
])

const PERSONALIZATION_TABS: readonly PersonalizationTab[] = ['theme', 'logo', 'font', 'language']

const props = withDefaults(defineProps<{ subpage?: string }>(), { subpage: '' })

const route = useRoute()
const router = useRouter()
const { t, tp, preference: localePreference, options: localeOptions, setLocale } = useI18n()
const release = useRuntimeConfig().public.release
const standalone = useMediaQuery('(display-mode: standalone)')
const reportUrl = computed(() => bugReportUrl(
  standalone.value ? 'PWA' : 'Web', release,
  t('settings.bugReport.title'), t('settings.bugReport.questions'),
))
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

const previewScene = computed<WebSceneName>(() => {
  if (appearance.bigPictureSceneMode === 'single') return appearance.bigPictureSingleScene
  if (appearance.bigPictureSceneMode === 'custom') return appearance.bigPictureScenePool[0] ?? 'aurora'
  return 'aurora'
})
const sceneCssRgb = (rgb: SceneRgb) => `rgb(${rgb.map(channel => Math.round(channel * 255)).join(' ')})`
const previewPaletteStyle = computed(() => {
  const palette = resolveScenesPalette(previewScene.value, null, null, appearance.scenesColorGrade)
  return {
    '--scenes-primary': sceneCssRgb(palette.primary),
    '--scenes-secondary': sceneCssRgb(palette.secondary),
    '--scenes-accent': sceneCssRgb(palette.accent),
    '--scenes-deep': sceneCssRgb(palette.deep),
    '--scenes-vignette': sceneCssRgb(palette.vignette),
    '--scenes-box-ink': SCENES_BOX_INK,
    '--scenes-blend-balance': String(appearance.scenesBlendBalance),
  }
})
const previewBadgeText = computed(() => {
  const sceneName = t(`player.scenes.${previewScene.value}`)
  const combo = appearance.scenesBlendMode !== 'none'
    ? `${sceneName} + ${t(`player.scenes.${appearance.scenesBlendScene}`)}`
    : sceneName
  return `${combo} · ${t(`player.scenesStudio.layouts.${appearance.scenesLayout}`)}`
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
    library.error = 'Copia la dirección desde la barra del navegador.'
  }
}

async function resumeConversions() {
  if (player.playing) return
  try {
    await $fetch('/api/conversions', { method: 'POST' })
    await library.refresh()
  } catch {
    library.error = 'No se pudo conectar con el PC.'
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
        <p class="settings-version">Openfy {{ release.version }} · {{ release.build }}</p>
      </div>
    </div>

    <section class="settings-panel settings-updates-card">
      <h2>{{ t('settings.updates.title') }}</h2>
      <div class="setting-row">
        <div>
          <h3>Openfy {{ release.version }} · {{ release.build }}</h3>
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

    <section class="settings-panel settings-bug-card" aria-labelledby="bug-report-title">
      <div class="settings-bug-row">
        <span class="settings-category-icon" aria-hidden="true">
          <OIcon name="mail" :size="20" />
        </span>
        <div class="settings-bug-copy">
          <h2 id="bug-report-title">{{ t('settings.bugReport.title') }}</h2>
          <p>{{ t('settings.bugReport.description') }}</p>
          <p class="settings-bug-address">{{ BUG_REPORT_ADDRESS }}</p>
        </div>
        <a class="button subtle" :href="reportUrl">
          <OIcon name="mail" :size="17" />
          {{ t('settings.bugReport.open') }}
        </a>
      </div>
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
            @update:model-value="appearance.bigPictureStyle = $event as BigPictureStyle"
          />
        </div>
        <template v-if="appearance.bigPictureStyle === 'scenes'">
          <div class="scenes-settings-block">
            <div
              class="scenes-studio-preview"
              data-testid="scenes-studio-preview"
              :data-scene="previewScene"
              :data-blend-mode="appearance.scenesBlendMode"
              :data-blend-scene="appearance.scenesBlendMode !== 'none' ? appearance.scenesBlendScene : undefined"
              :data-layout="appearance.scenesLayout"
              :data-typography="appearance.scenesTypography"
              :data-motion-style="appearance.scenesMotionStyle"
              :style="previewPaletteStyle"
            >
              <div class="scenes-studio-preview-bg" aria-hidden="true" />
              <div v-if="appearance.scenesBlendMode !== 'none'" class="scenes-studio-preview-blend" aria-hidden="true" />
              <div class="scenes-studio-preview-scrim" aria-hidden="true" />
              <div
                class="scenes-studio-preview-hud"
                :class="`is-hud-${appearance.scenesHudStyle}`"
                :data-hud-style="appearance.scenesHudStyle"
                aria-hidden="true"
              >
                <span class="preview-hud-cover" />
                <span class="preview-hud-copy">
                  <strong>{{ t('settings.playbackAndAppearance.studioPreview.trackTitle') }}</strong>
                  <span>{{ t('settings.playbackAndAppearance.studioPreview.trackArtist') }}</span>
                </span>
                <span class="preview-hud-heart"><OIcon name="heart" :size="12" /></span>
                <span class="preview-hud-bar"><span /></span>
              </div>
              <span class="scenes-studio-preview-badge">{{ previewBadgeText }}</span>
              <div class="scenes-studio-preview-stage" aria-hidden="true">
                <span class="preview-prev">{{ t('settings.playbackAndAppearance.studioPreview.prev') }}</span>
                <span class="preview-current">{{ t('settings.playbackAndAppearance.studioPreview.current') }}</span>
                <span class="preview-next">{{ t('settings.playbackAndAppearance.studioPreview.next') }}</span>
                <span v-if="appearance.scenesContextLine" class="preview-context">{{ t('settings.playbackAndAppearance.studioPreview.context') }}</span>
              </div>
            </div>

            <div class="scenes-studio-section">
              <div class="scenes-studio-section-head">
                <div>
                  <h3>{{ t('player.scenesStudio.presetsTitle') }}</h3>
                  <p class="muted">{{ t('player.scenesStudio.presetsDesc') }}</p>
                </div>
                <button type="button" class="scenes-reset-btn" data-testid="scenes-studio-reset" @click="appearance.resetScenesStudio()">
                  {{ t('player.scenesStudio.reset') }}
                </button>
              </div>
              <div class="scenes-presets-grid">
                <button
                  v-for="preset in SCENES_STUDIO_PRESETS"
                  :key="preset.id"
                  type="button"
                  class="scenes-preset-card"
                  :class="{ 'is-selected': appearance.activeScenesStudioPreset === preset.id }"
                  :aria-pressed="appearance.activeScenesStudioPreset === preset.id"
                  :data-testid="`studio-preset-${preset.id}`"
                  @click="appearance.applyScenesStudioPreset(preset.id)"
                >
                  <span
                    class="scenes-preset-orb"
                    :style="{ '--preset-a': preset.previewColors[0], '--preset-b': preset.previewColors[1], '--preset-deep': preset.previewColors[2] }"
                    aria-hidden="true"
                  />
                  <span class="scenes-preset-copy">
                    <strong>{{ t(`player.scenesStudio.presets.${preset.id}.name`) }}</strong>
                    <span>{{ t(`player.scenesStudio.presets.${preset.id}.desc`) }}</span>
                  </span>
                </button>
              </div>
            </div>

            <div class="scenes-studio-section">
              <div class="scenes-settings-heading">
                <h3>{{ t('settings.playbackAndAppearance.bigPictureSceneMode') }}</h3>
                <p class="muted">{{ t('settings.playbackAndAppearance.bigPictureSceneModeDesc') }}</p>
              </div>
              <div
                class="scenes-mode-segment"
                role="radiogroup"
                data-testid="big-picture-scene-mode"
                :aria-label="t('settings.playbackAndAppearance.bigPictureSceneMode')"
              >
                <button
                  type="button"
                  role="radio"
                  data-testid="scene-mode-auto"
                  :class="{ 'is-active': appearance.bigPictureSceneMode === 'auto' }"
                  :aria-checked="appearance.bigPictureSceneMode === 'auto'"
                  @click="appearance.setBigPictureSceneMode('auto')"
                >
                  {{ t('settings.playbackAndAppearance.sceneModeAuto') }}
                </button>
                <button
                  type="button"
                  role="radio"
                  data-testid="scene-mode-single"
                  :class="{ 'is-active': appearance.bigPictureSceneMode === 'single' }"
                  :aria-checked="appearance.bigPictureSceneMode === 'single'"
                  @click="appearance.setBigPictureSceneMode('single')"
                >
                  {{ t('settings.playbackAndAppearance.sceneModeSingle') }}
                </button>
                <button
                  type="button"
                  role="radio"
                  data-testid="scene-mode-custom"
                  :class="{ 'is-active': appearance.bigPictureSceneMode === 'custom' }"
                  :aria-checked="appearance.bigPictureSceneMode === 'custom'"
                  @click="appearance.setBigPictureSceneMode('custom')"
                >
                  {{ t('settings.playbackAndAppearance.sceneModeCustom') }}
                </button>
              </div>
              <template v-if="appearance.bigPictureSceneMode === 'auto'">
                <p class="muted">{{ t('settings.playbackAndAppearance.bigPictureSceneAutoHint') }}</p>
                <div class="scenes-auto-preview">
                  <span v-for="id in WEB_SCENES" :key="id" class="scenes-auto-chip">
                    <span class="scenes-swatch" :style="{ background: SCENE_SWATCHES[id] }" aria-hidden="true" />
                    {{ t(`player.scenes.${id}`) }}
                  </span>
                </div>
              </template>
              <div
                v-else-if="appearance.bigPictureSceneMode === 'single'"
                class="scenes-gallery"
                role="radiogroup"
                :aria-label="t('settings.playbackAndAppearance.bigPictureSceneSingleLabel')"
              >
                <button
                  v-for="id in WEB_SCENES"
                  :key="id"
                  type="button"
                  class="scene-tile"
                  :class="{ 'is-selected': appearance.bigPictureSingleScene === id }"
                  role="radio"
                  :aria-checked="appearance.bigPictureSingleScene === id"
                  :data-testid="`scene-tile-${id}`"
                  @click="appearance.selectSingleBigPictureScene(id)"
                >
                  <span class="scene-tile-preview" :data-scene="id" aria-hidden="true">
                    <span class="scene-tile-check">
                      <OIcon v-if="appearance.bigPictureSingleScene === id" name="check" :size="13" />
                    </span>
                  </span>
                  <span class="scene-tile-meta">
                    <strong>{{ t(`player.scenes.${id}`) }}</strong>
                    <span>{{ t(`settings.playbackAndAppearance.sceneDesc.${id}`) }}</span>
                  </span>
                </button>
              </div>
              <template v-else>
                <div class="scenes-gallery-header">
                  <span>{{ t('settings.playbackAndAppearance.bigPictureSceneCount', { count: appearance.bigPictureScenePool.length, total: WEB_SCENES.length }) }}</span>
                  <button
                    type="button"
                    class="scenes-gallery-action"
                    data-testid="scene-pool-all"
                    :disabled="appearance.bigPictureScenePool.length === WEB_SCENES.length"
                    @click="appearance.selectAllBigPictureScenes()"
                  >
                    {{ t('settings.playbackAndAppearance.bigPictureSceneSelectAll') }}
                  </button>
                </div>
                <div
                  class="scenes-gallery"
                  role="group"
                  :aria-label="t('settings.playbackAndAppearance.bigPictureSceneCustomLabel')"
                >
                  <button
                    v-for="id in WEB_SCENES"
                    :key="id"
                    type="button"
                    class="scene-tile is-custom"
                    :class="{ 'is-selected': appearance.bigPictureScenePool.includes(id) }"
                    role="checkbox"
                    :aria-checked="appearance.bigPictureScenePool.includes(id)"
                    :data-testid="`scene-tile-${id}`"
                    @click="appearance.toggleBigPictureSceneInPool(id)"
                  >
                    <span class="scene-tile-preview" :data-scene="id" aria-hidden="true">
                      <span class="scene-tile-check">
                        <OIcon v-if="appearance.bigPictureScenePool.includes(id)" name="check" :size="13" />
                      </span>
                    </span>
                    <span class="scene-tile-meta">
                      <strong>{{ t(`player.scenes.${id}`) }}</strong>
                      <span>{{ t(`settings.playbackAndAppearance.sceneDesc.${id}`) }}</span>
                    </span>
                  </button>
                </div>
              </template>
            </div>

            <div class="scenes-studio-section">
              <div class="scenes-studio-section-head">
                <div>
                  <h3>{{ t('player.scenesStudio.blendMode') }}</h3>
                  <p class="muted">{{ t('player.scenesStudio.blendModeDesc') }}</p>
                </div>
              </div>
              <div class="scenes-segment" role="radiogroup" :aria-label="t('player.scenesStudio.blendMode')">
                <button
                  v-for="mode in SCENES_BLEND_MODES"
                  :key="mode"
                  type="button"
                  role="radio"
                  :class="{ 'is-active': appearance.scenesBlendMode === mode }"
                  :aria-checked="appearance.scenesBlendMode === mode"
                  :data-testid="`scene-blend-${mode}`"
                  @click="appearance.scenesBlendMode = mode"
                >
                  {{ t(`player.scenesStudio.blendModes.${mode}`) }}
                </button>
              </div>
              <template v-if="appearance.scenesBlendMode !== 'none'">
                <div class="scenes-control-group">
                  <span class="scenes-control-label">{{ t('player.scenesStudio.blendScene') }}</span>
                  <div class="scenes-mini-chips" role="radiogroup" :aria-label="t('player.scenesStudio.blendScene')">
                    <button
                      v-for="id in WEB_SCENES"
                      :key="id"
                      type="button"
                      role="radio"
                      class="scenes-mini-chip"
                      :class="{ 'is-selected': appearance.scenesBlendScene === id }"
                      :aria-checked="appearance.scenesBlendScene === id"
                      :data-testid="`scene-blend-target-${id}`"
                      @click="appearance.scenesBlendScene = id"
                    >
                      <span class="scenes-swatch" :style="{ background: SCENE_SWATCHES[id] }" aria-hidden="true" />
                      <span>{{ t(`player.scenes.${id}`) }}</span>
                    </button>
                  </div>
                </div>
                <div class="scenes-control-group">
                  <div class="scenes-slider-row">
                    <span class="scenes-control-label">{{ t('player.scenesStudio.blendBalance') }}</span>
                    <span class="scenes-slider-value">{{ Math.round(appearance.scenesBlendBalance * 100) }}%</span>
                  </div>
                  <input
                    type="range"
                    class="scenes-range"
                    data-testid="scene-blend-balance"
                    :aria-label="t('player.scenesStudio.blendBalance')"
                    min="15"
                    max="85"
                    step="1"
                    :value="Math.round(appearance.scenesBlendBalance * 100)"
                    @input="appearance.scenesBlendBalance = Number(($event.target as HTMLInputElement).value) / 100"
                  >
                </div>
              </template>
            </div>

            <div class="scenes-studio-section">
              <div class="scenes-studio-section-head">
                <div>
                  <h3>{{ t('player.scenesStudio.colorModeTitle') }}</h3>
                  <p class="muted">{{ t('player.scenesStudio.colorModeDesc') }}</p>
                </div>
              </div>
              <div class="scenes-segment" role="radiogroup" :aria-label="t('player.scenesStudio.colorMode')">
                <button
                  v-for="mode in SCENES_COLOR_MODES"
                  :key="mode"
                  type="button"
                  role="radio"
                  :class="{ 'is-active': appearance.scenesColorMode === mode }"
                  :aria-checked="appearance.scenesColorMode === mode"
                  :data-testid="`scene-color-mode-${mode}`"
                  @click="appearance.scenesColorMode = mode"
                >
                  {{ t(`player.scenesStudio.colorModes.${mode}`) }}
                </button>
              </div>
              <div v-if="appearance.scenesColorMode === 'preset'" class="scenes-color-presets" role="radiogroup" :aria-label="t('player.scenesStudio.colorModes.preset')">
                <button
                  v-for="id in SCENES_COLOR_PRESETS"
                  :key="id"
                  type="button"
                  role="radio"
                  class="scenes-color-card"
                  :class="{ 'is-selected': appearance.scenesColorPreset === id }"
                  :aria-checked="appearance.scenesColorPreset === id"
                  :data-testid="`scene-color-preset-${id}`"
                  @click="appearance.scenesColorPreset = id"
                >
                  <span class="scenes-color-swatches" aria-hidden="true">
                    <span :style="{ background: SCENES_COLOR_PRESET_SWATCHES[id].primary }" />
                    <span :style="{ background: SCENES_COLOR_PRESET_SWATCHES[id].secondary }" />
                    <span :style="{ background: SCENES_COLOR_PRESET_SWATCHES[id].deep }" />
                  </span>
                  <span>{{ t(`player.scenesStudio.colorPresets.${id}`) }}</span>
                </button>
              </div>
              <div v-else-if="appearance.scenesColorMode === 'custom'" class="scenes-custom-colors">
                <label class="scenes-color-field">
                  <span>{{ t('player.scenesStudio.customPrimary') }}</span>
                  <input
                    type="color"
                    data-testid="scene-custom-primary"
                    :aria-label="t('player.scenesStudio.customPrimary')"
                    :value="appearance.scenesCustomPrimary"
                    @input="appearance.scenesCustomPrimary = ($event.target as HTMLInputElement).value"
                  >
                  <code>{{ appearance.scenesCustomPrimary.toUpperCase() }}</code>
                </label>
                <label class="scenes-color-field">
                  <span>{{ t('player.scenesStudio.customSecondary') }}</span>
                  <input
                    type="color"
                    data-testid="scene-custom-secondary"
                    :aria-label="t('player.scenesStudio.customSecondary')"
                    :value="appearance.scenesCustomSecondary"
                    @input="appearance.scenesCustomSecondary = ($event.target as HTMLInputElement).value"
                  >
                  <code>{{ appearance.scenesCustomSecondary.toUpperCase() }}</code>
                </label>
                <div class="scenes-harmony-row">
                  <button
                    v-for="harmony in SCENES_HARMONIES"
                    :key="harmony"
                    type="button"
                    class="scenes-harmony-btn"
                    :data-testid="`scene-harmony-${harmony}`"
                    @click="appearance.applyScenesHarmony(harmony)"
                  >
                    {{ t(`player.scenesStudio.harmonies.${harmony}`) }}
                  </button>
                </div>
              </div>
              <div class="scenes-control-group">
                <div class="scenes-slider-row">
                  <span class="scenes-control-label">{{ t('player.scenesStudio.hueShift') }}</span>
                  <span class="scenes-slider-value">{{ appearance.scenesHueShift > 0 ? `+${appearance.scenesHueShift}` : appearance.scenesHueShift }}°</span>
                </div>
                <input
                  type="range"
                  class="scenes-range"
                  data-testid="scene-hue-shift"
                  :aria-label="t('player.scenesStudio.hueShift')"
                  min="-60"
                  max="60"
                  step="1"
                  :value="appearance.scenesHueShift"
                  @input="appearance.scenesHueShift = Number(($event.target as HTMLInputElement).value)"
                >
              </div>
              <div class="scenes-control-grid">
                <div class="scenes-control-group">
                  <span class="scenes-control-label">{{ t('player.scenesStudio.intensity') }}</span>
                  <div class="scenes-segment" role="radiogroup" :aria-label="t('player.scenesStudio.intensity')">
                    <button
                      v-for="level in SCENES_COLOR_INTENSITIES"
                      :key="level"
                      type="button"
                      role="radio"
                      :class="{ 'is-active': appearance.scenesColorIntensity === level }"
                      :aria-checked="appearance.scenesColorIntensity === level"
                      :data-testid="`scene-intensity-${level}`"
                      @click="appearance.scenesColorIntensity = level"
                    >
                      {{ t(`player.scenesStudio.intensities.${level}`) }}
                    </button>
                  </div>
                </div>
                <div class="scenes-control-group">
                  <span class="scenes-control-label">{{ t('player.scenesStudio.atmosphere') }}</span>
                  <div class="scenes-segment" role="radiogroup" :aria-label="t('player.scenesStudio.atmosphere')">
                    <button
                      v-for="atm in SCENES_ATMOSPHERES"
                      :key="atm"
                      type="button"
                      role="radio"
                      :class="{ 'is-active': appearance.scenesAtmosphere === atm }"
                      :aria-checked="appearance.scenesAtmosphere === atm"
                      :data-testid="`scene-atmosphere-${atm}`"
                      @click="appearance.scenesAtmosphere = atm"
                    >
                      {{ t(`player.scenesStudio.atmospheres.${atm}`) }}
                    </button>
                  </div>
                </div>
              </div>
            </div>

            <div class="scenes-studio-section">
              <div class="scenes-studio-section-head">
                <div>
                  <h3>{{ t('player.scenesStudio.styleTitle') }}</h3>
                  <p class="muted">{{ t('player.scenesStudio.styleDesc') }}</p>
                </div>
              </div>
              <div class="scenes-control-grid">
                <div class="scenes-control-group">
                  <span class="scenes-control-label">{{ t('player.scenesStudio.layout') }}</span>
                  <div class="scenes-segment" role="radiogroup" :aria-label="t('player.scenesStudio.layout')">
                    <button
                      v-for="item in SCENES_LAYOUTS"
                      :key="item"
                      type="button"
                      role="radio"
                      :class="{ 'is-active': appearance.scenesLayout === item }"
                      :aria-checked="appearance.scenesLayout === item"
                      :data-testid="`scene-layout-${item}`"
                      @click="appearance.scenesLayout = item"
                    >
                      {{ t(`player.scenesStudio.layouts.${item}`) }}
                    </button>
                  </div>
                </div>
                <div class="scenes-control-group">
                  <span class="scenes-control-label">{{ t('player.scenesStudio.typography') }}</span>
                  <div class="scenes-segment" role="radiogroup" :aria-label="t('player.scenesStudio.typography')">
                    <button
                      v-for="item in SCENES_TYPOGRAPHIES"
                      :key="item"
                      type="button"
                      role="radio"
                      :class="{ 'is-active': appearance.scenesTypography === item }"
                      :aria-checked="appearance.scenesTypography === item"
                      :data-testid="`scene-typography-${item}`"
                      @click="appearance.scenesTypography = item"
                    >
                      {{ t(`player.scenesStudio.typographies.${item}`) }}
                    </button>
                  </div>
                </div>
                <div class="scenes-control-group">
                  <span class="scenes-control-label">{{ t('player.scenesStudio.motionStyle') }}</span>
                  <div class="scenes-segment" role="radiogroup" :aria-label="t('player.scenesStudio.motionStyle')">
                    <button
                      v-for="item in SCENES_MOTION_STYLES"
                      :key="item"
                      type="button"
                      role="radio"
                      :class="{ 'is-active': appearance.scenesMotionStyle === item }"
                      :aria-checked="appearance.scenesMotionStyle === item"
                      :data-testid="`scene-motion-style-${item}`"
                      @click="appearance.scenesMotionStyle = item"
                    >
                      {{ t(`player.scenesStudio.motionStyles.${item}`) }}
                    </button>
                  </div>
                </div>
                <div class="scenes-control-group">
                  <span class="scenes-control-label">{{ t('player.scenesStudio.motionSpeed') }}</span>
                  <div class="scenes-segment" role="radiogroup" :aria-label="t('player.scenesStudio.motionSpeed')">
                    <button
                      v-for="item in SCENES_MOTION_SPEEDS"
                      :key="item"
                      type="button"
                      role="radio"
                      :class="{ 'is-active': appearance.scenesMotionSpeed === item }"
                      :aria-checked="appearance.scenesMotionSpeed === item"
                      :data-testid="`scene-motion-speed-${item}`"
                      @click="appearance.scenesMotionSpeed = item"
                    >
                      {{ t(`player.scenesStudio.motionSpeeds.${item}`) }}
                    </button>
                  </div>
                </div>
                <div class="scenes-control-group">
                  <span class="scenes-control-label">{{ t('player.scenesStudio.hudStyle') }}</span>
                  <div class="scenes-segment" role="radiogroup" :aria-label="t('player.scenesStudio.hudStyle')">
                    <button
                      v-for="item in SCENES_HUD_STYLES"
                      :key="item"
                      type="button"
                      role="radio"
                      :class="{ 'is-active': appearance.scenesHudStyle === item }"
                      :aria-checked="appearance.scenesHudStyle === item"
                      :data-testid="`scene-hud-style-${item}`"
                      @click="appearance.scenesHudStyle = item"
                    >
                      {{ t(`player.scenesStudio.hudStyles.${item}`) }}
                    </button>
                  </div>
                </div>
              </div>
            </div>
          </div>
          <div class="setting-row">
            <div>
              <h3>{{ t('player.scenesStudio.hudInIdle') }}</h3>
              <p>{{ t('player.scenesStudio.hudInIdleDesc') }}</p>
            </div>
            <label class="switch"><input v-model="appearance.scenesHudInIdle" type="checkbox" switch data-testid="scenes-hud-in-idle" :aria-label="t('player.scenesStudio.hudInIdle')"><span></span></label>
          </div>
          <div class="setting-row">
            <div>
              <h3>{{ t('settings.playbackAndAppearance.scenesContextLine') }}</h3>
              <p>{{ t('settings.playbackAndAppearance.scenesContextLineDesc') }}</p>
            </div>
            <label class="switch"><input v-model="appearance.scenesContextLine" type="checkbox" switch data-testid="scenes-context-line" :aria-label="t('settings.playbackAndAppearance.scenesContextLine')"><span></span></label>
          </div>
        </template>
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
      <p class="small muted">{{ t('settings.diagnostics.footer', { version: release.version, offlineState: downloads.available ? t('settings.diagnostics.offlineReady') : t('settings.diagnostics.offlineProdOnly') }) }}</p>
    </section>
  </template>
</template>
