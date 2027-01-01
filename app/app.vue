<script setup lang="ts">
import { reconnectDelay } from '../shared/utils/startup'
import { resolveChromeWebLogo } from '../shared/utils/branding'
import { clayTint } from '../shared/utils/clay-tint'
import { colorLogo } from '../shared/utils/theme-colors'
import type { PageChromeColors } from './composables/usePageChrome'
import './assets/artist-chrome.css'
import './assets/page-chrome.css'
import './assets/motion-ui.css'
import './assets/motion-ui-mobile.css'
const appearance = useAppearanceStore()
let themeSwitchFrame = 0
watch([() => appearance.theme, () => appearance.resolvedMode], () => {
  if (!import.meta.client) return
  const root = document.documentElement
  root.classList.add('theme-switching')
  cancelAnimationFrame(themeSwitchFrame)
  themeSwitchFrame = requestAnimationFrame(() => {
    themeSwitchFrame = requestAnimationFrame(() => {
      root.classList.remove('theme-switching')
      themeSwitchFrame = 0
    })
  })
}, { flush: 'sync' })
const { t, tp, locale } = useI18n()
useHead({ htmlAttrs: { lang: () => locale.value } })
const library = useLibraryStore()
const downloads = useDownloadsStore()
const player = usePlayerStore()
const lyrics = useLyricsStore()
watch(() => library.connected, (connected) => {
  if (!connected) return
  void lyrics.onOnline().catch(() => {})
  void $fetch('/api/lyrics/backfill', { method: 'POST', retry: 0 }).catch(() => {})
})
const route = useRoute()
const friendsOpen = useState('friends-open', () => false)
const friendsDrawer = ref(true)
const friendsSurface = ref<{ friends(): void }>()
const friendsVisible = computed(() => friendsOpen.value || route.path === '/friends')
watch(() => route.fullPath, () => { friendsOpen.value = false; friendsDrawer.value = true })
function closeFriends() {
  friendsOpen.value = false
  if (route.path === '/friends') void navigateTo('/', { replace: true })
}
function toggleFriends() {
  if (!friendsVisible.value) { friendsDrawer.value = true; friendsOpen.value = true }
  else if (!friendsDrawer.value) friendsSurface.value?.friends()
  else closeFriends()
}
const artistPalette = useArtistShellPalette()
const artistChrome = computed(() => artistPalette.value?.path === route.path ? artistPalette.value.theme : undefined)
const artistHeaderState = useArtistHeaderState()
const artistHeader = computed(() => artistHeaderState.value?.path === route.path ? artistHeaderState.value : undefined)
const artistChromeStyle = computed(() => artistChrome.value && {
  '--artist-base': artistChrome.value.base,
  '--artist-secondary': artistChrome.value.secondary,
  '--artist-deep': artistChrome.value.deep,
})
/** The frame takes the colour of the album or artist on screen: sidebar, top bar, player and tab bar (page-chrome.css). */
const pageChromeState = usePageChromeState()
const pageChrome = computed<PageChromeColors | undefined>(() => {
  if (pageChromeState.value?.path === route.path) return pageChromeState.value.colors
  const theme = artistChrome.value
  return theme && { background: theme.base, surface: theme.surface, muted: '#EDEDF0', edge: theme.deep }
})
const CLAY_TINT_VARS = {
  slab: '--clay-tint-slab',
  surface: '--clay-tint-surface',
  raised: '--clay-tint-raised',
  well: '--clay-tint-well',
  boundary: '--clay-tint-boundary',
  text: '--clay-tint-text',
  textMuted: '--clay-tint-text-muted',
  accent: '--clay-tint-accent',
  onAccent: '--clay-tint-on-accent',
  dropContact: '--clay-tint-drop-contact',
  dropAmbient: '--clay-tint-drop-ambient',
  highlight: '--clay-tint-highlight',
  shade: '--clay-tint-shade',
} as const
watch([pageChrome, () => appearance.theme], ([colors, theme]) => {
  if (!import.meta.client) return
  const root = document.documentElement
  root.classList.toggle('page-chrome', !!colors)
  for (const key of ['background', 'surface', 'muted', 'edge'] as const) {
    if (colors) root.style.setProperty(`--chrome-${key}`, colors[key])
    else root.style.removeProperty(`--chrome-${key}`)
  }
  if (colors) root.style.setProperty('--chrome-accent', colorLogo(colors.background).accent)
  else root.style.removeProperty('--chrome-accent')
  const tinted = theme === 'clay' && colors ? clayTint(colors.background) : undefined
  for (const [key, cssVar] of Object.entries(CLAY_TINT_VARS) as [keyof typeof CLAY_TINT_VARS, string][]) {
    if (tinted) root.style.setProperty(cssVar, tinted[key])
    else root.style.removeProperty(cssVar)
  }
}, { immediate: true })
const chromeLogo = computed(() => resolveChromeWebLogo(appearance.resolvedLogo, appearance.logo, pageChrome.value?.background))
const importOpen = useState('importOpen', () => false)
const playlistOpen = useState('playlistOpen', () => false)
const playlistName = ref('')
const fileInput = ref<HTMLInputElement>()
const folderInput = ref<HTMLInputElement>()
const startup = useStartupStore()
const ready = computed(() => startup.coreReady)
useSocial().observe()
const hidden = ref(false)
const updates = useUpdatesStore()
const releaseNotes = useReleaseNotesStore()
const nav = computed(() => [
  { to: '/', icon: 'home', label: t('nav.home') },
  { to: '/search', icon: 'search', label: t('nav.search') },
  { to: '/library', icon: 'library', label: t('library.title') },
])
const currentNav = (path: string) => route.path === path || (path === '/search' && route.path.startsWith('/music/'))
/** Phone tabs behave like iOS navigation stacks: a detail page keeps the tab it was opened from. */
const tabRoots = ['/', '/search', '/library', '/downloads']
const tabFor = (path: string) => tabRoots.includes(path) ? path : path.startsWith('/music/') ? '/search'
  : ['/album/', '/artist/', '/playlist/'].some(prefix => path.startsWith(prefix)) || ['/favorites', '/most-played', '/recap'].includes(path) || path.startsWith('/recap/') ? '/library' : '/'
const activeTab = ref(tabFor(route.path))
watch(() => route.path, path => {
  if (tabRoots.includes(path)) activeTab.value = path
  else if (path === '/recap' || path.startsWith('/recap/')) activeTab.value = '/library'
})
/** Tapping the tab you are already on scrolls back to the top (and re-tapping Search focuses the field). */
function tabClick(to: string) {
  if (route.path === to) {
    if (to === '/search') document.getElementById('global-search')?.focus({ preventScroll: true })
    window.scrollTo({ top: 0, behavior: prefersReducedMotion() ? 'instant' : 'smooth' })
  }
}
const coarsePointer = useMediaQuery('(pointer: coarse)')
const phone = usePhone()
/** iOS 26/27 tab bar: scrolling down shrinks it to the current tab and docks the mini player beside it; scrolling up restores it. */
const compactDock = ref(false)
let lastScroll = 0, scrollFrame = 0
function trackScroll() {
  if (scrollFrame) return
  scrollFrame = requestAnimationFrame(() => {
    scrollFrame = 0
    const maxScroll = Math.max(0, document.documentElement.scrollHeight - window.innerHeight)
    const y = Math.min(maxScroll, Math.max(0, window.scrollY)), delta = y - lastScroll
    if (y < 80) { compactDock.value = false; lastScroll = y }
    else if (Math.abs(delta) > 8) { compactDock.value = delta > 0; lastScroll = y }
  })
}
watch(() => route.path, () => { compactDock.value = false; lastScroll = 0 })
/** A tap on the shrunken tab bar restores it instead of navigating. */
function expandDock(event: Event) { if (!compactDock.value) return; event.preventDefault(); event.stopPropagation(); compactDock.value = false }
let polling: ReturnType<typeof setInterval> | undefined
let lastPoll = 0, reconnectAttempt = 0
let refreshing = false
function visibility() { hidden.value = document.hidden; document.documentElement.classList.toggle('motion-paused', hidden.value); if (!hidden.value) void library.refresh().then(() => useTelemetryStore().refresh()) }
async function selectFiles(event: Event) {
  const target = event.target as HTMLInputElement
  importOpen.value = false
  if (target.files?.length) await library.importFiles(target.files)
  target.value = ''
}
async function createPlaylist() {
  const playlist = await library.createPlaylist(playlistName.value.trim())
  if (playlist) { playlistOpen.value = false; playlistName.value = ''; await navigateTo(`/playlist/${playlist.id}`) }
}

function offline() { library.connected = false }
function online() {
  void library.refresh()
  void lyrics.onOnline().catch(() => {})
  if (library.connected) void $fetch('/api/lyrics/backfill', { method: 'POST', retry: 0 }).catch(() => {})
}
async function open() {
  await startup.start(async signal => {
    await startup.stage('library', () => library.initialize(signal))
    signal.throwIfAborted()
    await startup.stage('downloads', () => downloads.initialize())
    signal.throwIfAborted()
    await startup.stage('player', () => player.initialize())
    signal.throwIfAborted()
    const telemetry = useTelemetryStore()
    if (!telemetry.hasCachedStats) void startup.track(telemetry.refresh())
  })
}
async function revealed() {
  await nextTick()
  document.getElementById('main')?.focus({ preventScroll: true })
  if (!polling) {
    lastPoll = Date.now()
    void updates.initialize()
    releaseNotes.initialize()
    document.addEventListener('visibilitychange', visibility)
    window.addEventListener('online', online)
    window.addEventListener('offline', offline)
    polling = setInterval(() => {
      if (document.hidden || refreshing) return
      const active = library.jobs.some(job => job.state === 'processing') || library.tracks.some(track => ['pending', 'running'].includes(track.conversion))
        || Object.values(downloads.records).some(record => ['preparing', 'queued', 'downloading'].includes(record.state))
      // An unreachable PC is retried quickly at first, so the app reconnects on its own when it returns.
      const wait = !library.connected ? reconnectDelay(reconnectAttempt) : active ? 2500 : 30000
      if (Date.now() - lastPoll < wait) return
      refreshing = true; lastPoll = Date.now()
      void library.refresh().then(() => { reconnectAttempt = library.connected ? 0 : reconnectAttempt + 1; return useTelemetryStore().refresh() }).finally(() => { refreshing = false })
    }, 2500)
  }
}
onMounted(() => { void open(); window.addEventListener('scroll', trackScroll, { passive: true }) })
const sidebarNavRef = ref<HTMLElement>()
const mainRef = ref<HTMLElement>()
useSlidingIndicator(sidebarNavRef, 'a.current', () => [route.path, locale.value], { desktopOnly: true })
function syncMainChips(animate = true) {
  if (!import.meta.client) return
  const root = mainRef.value
  if (!root) return
  if (!appearance.effectiveMotionUi) {
    root.querySelectorAll('.filter-chips > .motion-pill').forEach(node => node.remove())
    return
  }
  for (const chips of root.querySelectorAll<HTMLElement>('.filter-chips')) {
    syncElementIndicator(chips, 'button.chosen, button[aria-selected="true"]', animate)
  }
}
function onMainClick(event: MouseEvent) {
  if (!appearance.effectiveMotionUi) return
  const target = event.target as HTMLElement | null
  if (!target?.closest('.filter-chips button')) return
  void nextTick(() => syncMainChips(true))
}
const search = useSearchStore()
watch([() => route.path, () => route.query.tab, () => appearance.effectiveMotionUi, () => search.category, () => locale.value], ([path, , , , loc], [oldPath, , , , oldLoc]) => {
  const sameContext = path === oldPath && loc === oldLoc
  void nextTick(() => syncMainChips(sameContext || path === '/search'))
}, { flush: 'post' })
onBeforeUnmount(() => { window.removeEventListener('scroll', trackScroll); cancelAnimationFrame(scrollFrame); cancelAnimationFrame(themeSwitchFrame); startup.cancel(); if (polling) clearInterval(polling); document.removeEventListener('visibilitychange', visibility); window.removeEventListener('online', online); window.removeEventListener('offline', offline) })
</script>

<template>
  <StartupScreen @retry="open" @revealed="revealed" />
  <MotionToast />
  <div class="app-shell" :style="artistChromeStyle" :inert="startup.blocked" :aria-hidden="startup.blocked ? true : undefined" :class="{ 'artist-chrome': artistChrome, 'motion-paused': hidden, 'has-queue': player.queueOpen, 'has-mini': !!player.current, 'dock-compact': phone && compactDock && !!player.current, 'startup-pending': !startup.coreReady }">
    <a href="#main" class="skip-link">{{ t('common.skipToContent') }}</a>
    <div class="status-backdrop" aria-hidden="true" />
    <aside class="sidebar glass" :aria-label="t('nav.mainLabel')">
      <NuxtLink to="/" class="brand" :aria-label="t('nav.brandHome')"><img :src="chromeLogo.logoUrl" :class="{ 'is-custom': chromeLogo.isCustom }" alt="" width="34" height="34"><span>openfy<span class="brand-dot">.</span></span></NuxtLink>
      <nav ref="sidebarNavRef"><NuxtLink v-for="item in nav.filter(item => item.to !== '/search')" :key="item.to" :to="item.to" :class="{ current: currentNav(item.to) }"><OIcon :name="item.icon" />{{ item.label }}</NuxtLink>
      </nav>
      <div class="sidebar-library"><header><span>{{ t('nav.yourCollection') }}</span><button class="icon-button" :disabled="!library.connected" :aria-label="t('collection.createPlaylist')" @click="playlistOpen = true"><OIcon name="plus" :size="19" /></button></header>
        <NuxtLink to="/most-played" class="collection-link" :class="{ current: route.path === '/most-played' || route.path === '/recap' || route.path.startsWith('/recap/') }"><span class="download-cover"><OIcon name="headphones" :size="23" /></span><span class="track-copy"><strong>{{ t('nav.mostPlayed') }}</strong><span>{{ t('nav.historySubtitle') }}</span></span></NuxtLink>
        <NuxtLink to="/favorites" class="collection-link" :class="{ current: route.path === '/favorites' }"><AlbumCover favorite /><span class="track-copy"><strong>{{ t('nav.favorites') }}</strong><span>{{ tp('counts.song', [...library.collectionMap.values()].filter(t => t.favorite).length) }}</span></span></NuxtLink>
        <NuxtLink to="/downloads" class="collection-link" :class="{ current: route.path === '/downloads' }"><span class="download-cover"><OIcon name="download" :size="23" /></span><span class="track-copy"><strong>{{ t('nav.downloads') }}</strong><span>{{ t('nav.onThisDevice') }}</span></span></NuxtLink>
        <NuxtLink v-for="playlist in library.playlists" :key="playlist.id" :to="`/playlist/${playlist.id}`" class="collection-link" :class="{ current: route.path === `/playlist/${playlist.id}` }"><AlbumCover :src="library.collectionMap.get(playlist.trackIds[0] || '')?.artwork" /><span class="track-copy"><strong>{{ playlist.name }}</strong><span>{{ t('common.playlist') }} · {{ tp('counts.song', playlist.trackIds.length) }}</span></span></NuxtLink>
        <div v-if="!library.playlists.length" class="sidebar-empty"><p>{{ t('library.empty.playlistsTitle') }}</p><span>{{ t('library.empty.playlistsSidebarSubtitle') }}</span><button class="button subtle" :disabled="!library.connected" @click="playlistOpen = true">{{ t('collection.createPlaylist') }}</button></div>
      </div>
      <footer><NuxtLink to="/settings" :class="{ current: route.path === '/settings' || route.path.startsWith('/settings/') }"><OIcon name="settings" />{{ t('nav.settings') }}</NuxtLink><span class="connection" :class="{ connected: library.connected }"><i></i>{{ library.connected ? t('connection.pcConnected') : t('connection.pcDisconnected') }}</span></footer>
    </aside>

    <div class="main-column" :class="{ 'search-active': route.path === '/search', 'artist-tinted': artistChrome && route.path.startsWith('/music/artist/') }">
      <header class="topbar" :class="{ 'topbar-scrolled': artistHeader?.scrolled }">
        <div class="topbar-left">
          <button v-if="artistHeader?.back" class="topbar-back" aria-label="Volver" @click="artistHeader.back()"><OIcon name="back" :size="20" /></button>
          <DetailBar v-else-if="route.path.startsWith('/music/artist/')" variant="icon" fallback="/search" />
          <NuxtLink v-else to="/" class="mobile-brand" :aria-label="t('nav.brandHome')" @click="tabClick('/')">openfy<span class="brand-dot">.</span></NuxtLink>
          <div v-if="artistHeader" class="topbar-artist-mini" :class="{ visible: artistHeader.scrolled }" :aria-hidden="!artistHeader.scrolled">
            <button
              type="button"
              v-if="!artistHeader.back || artistHeader.canPlay"
              class="topbar-artist-play"
              :disabled="!artistHeader.canPlay || !artistHeader.scrolled"
              :tabindex="artistHeader.scrolled ? 0 : -1"
              :aria-label="`Reproducir ${artistHeader.name}`"
              @click="artistHeader.play()"
            >
              <OIcon name="play" :size="15" />
            </button>
            <span class="topbar-artist-name">{{ artistHeader.name }}</span>
          </div>
        </div>
        <GlobalSearchField />
        <div class="topbar-actions"><button class="button subtle import-top" :disabled="!library.connected || library.importing" @click="importOpen = true"><OIcon :name="library.importing ? 'loading' : 'plus'" :size="18" :class="{ spin: library.importing }" />{{ library.importing ? t('import.importingButton') : t('home.importMusic') }}</button>
          <button class="icon-button open-friends" aria-label="Amigos" title="Amigos" :aria-expanded="friendsVisible && friendsDrawer" @click="toggleFriends"><OIcon name="friends" :size="21"/></button>
          <NuxtLink class="avatar" to="/settings" :aria-label="t('nav.openSettings')" :title="t('nav.settings')"><OIcon name="settings" :size="18" /></NuxtLink></div>
      </header>
      <main id="main" ref="mainRef" tabindex="-1" @click="onMainClick">
        <Transition name="notice"><div v-if="ready && !library.connected" class="notice offline-notice"><OIcon name="offline" :size="18" /><span>{{ t('connection.pcOfflineNotice') }}</span><button @click="library.refresh">{{ t('common.retry') }}</button></div></Transition>
        <Transition name="notice"><div v-if="library.importing" class="notice" role="status"><OIcon name="loading" class="spin" :size="18" /><span>{{ t('import.importingLabel', { label: library.importLabel }) }}</span></div></Transition>
        <Transition name="notice"><div v-if="updates.available && route.path !== '/settings'" class="notice" role="status"><span>{{ updates.status }}</span><button @click="updates.apply(true)">{{ t('settings.updates.applyAndRestart') }}</button><button @click="updates.postpone">{{ t('settings.updates.postpone') }}</button></div></Transition>
        <NuxtPage v-if="ready" />
        <LazyFriendsSurface v-if="ready && friendsVisible" ref="friendsSurface" :key="route.fullPath" @drawer="friendsDrawer = $event" @close="closeFriends" />
      </main>
    </div>
    <PlayerBar />
    <AlertNotice v-if="!player.expanded" />
    <MobileTabBar
      :items="[...nav, { to: '/downloads', icon: 'download', label: t('nav.downloads') }]"
      :active-tab="activeTab"
      :compact="phone && compactDock && !!player.current"
      @tab-click="tabClick"
      @expand-dock="expandDock"
    />
  </div>
  <AppDialog :open="importOpen" :title="t('import.title')" @close="importOpen = false"><p class="muted">{{ t('import.subtitle') }}</p><div class="import-options"><button class="menu-action" @click="fileInput?.click()"><OIcon name="music" />{{ t('import.selectFiles') }}</button><button v-if="!coarsePointer" class="menu-action" @click="folderInput?.click()"><OIcon name="folder" />{{ t('import.selectFolder') }}</button></div><p class="small muted">{{ t('import.formatsHint') }}<br>{{ t('import.iphoneHint') }}</p></AppDialog>
  <ReleaseNotesDialog />
  <input ref="fileInput" data-testid="file-input" type="file" accept=".mp3,.aac,.m4a,.flac" multiple hidden @change="selectFiles">
  <input ref="folderInput" type="file" webkitdirectory multiple hidden @change="selectFiles">
  <AppDialog :open="playlistOpen" :title="t('collection.newPlaylist')" @close="playlistOpen = false"><form @submit.prevent="createPlaylist"><label for="playlist-name">{{ t('collection.playlistNameLabel') }}</label><input id="playlist-name" v-model="playlistName" maxlength="100" :placeholder="t('collection.playlistNamePlaceholder')" required autocomplete="off"><button class="button primary" type="submit" :disabled="!playlistName.trim() || !library.connected">{{ t('collection.createPlaylist') }}</button></form></AppDialog>
</template>
