<script setup lang="ts">
import type { ProfilePalette } from '../../social/client/profile-theme'
import SocialPanel from '../../social/client/SocialPanel.vue'
import { parseReference } from '../../social/shared/links'
const { ensure, social } = useSocial()
const route = useRoute()
const emit = defineEmits<{ close: [], drawer: [active: boolean] }>()
const drawer = ref(true)
const shell = useArtistShellPalette()
const chrome = usePageChromeState()
const prior = { path: route.path, shell: shell.value, chrome: chrome.value, scroll: 0 }
const parent = ref<HTMLElement>()
const previousFocus = import.meta.client ? document.activeElement as HTMLElement | null : null
function layout(active: boolean) {
  if (!active && drawer.value) prior.scroll = window.scrollY
  const restoring = active && !drawer.value
  drawer.value = active
  emit('drawer', active)
  if (restoring) void nextTick(restore)
}
function restore() {
  if (route.path !== prior.path) return
  if (!shell.value && prior.shell) shell.value = prior.shell
  if (!chrome.value && prior.chrome) chrome.value = prior.chrome
  window.scrollTo({ top: prior.scroll, behavior: 'instant' })
}
onMounted(() => { parent.value?.querySelector<HTMLElement>('.of-dismiss')?.focus({ preventScroll: true }) })
onUnmounted(() => {
  if (!drawer.value) restore()
  if (previousFocus?.isConnected) previousFocus.focus({ preventScroll: true })
})
defineExpose({ friends: () => panel.value?.friends() })
const profile = shallowRef<ProfilePalette>()
const panel = ref<InstanceType<typeof SocialPanel>>()
const header = useArtistHeaderState()
const previousHeader = header.value
let ownHeader = false
function heading(value?: { name: string, scrolled: boolean, canPlay: boolean }) {
  if (value) ownHeader = true
  if (value) header.value = { ...value, path: route.path, back: () => panel.value?.back(), play: () => panel.value?.playProfile() }
  else if (ownHeader) { header.value = previousHeader; ownHeader = false }
}
useArtistShellTheme(() => {
  const p = profile.value
  return p && { base: p['--of-top'], deep: p['--of-bg'], secondary: p['--of-surface'], surface: p['--of-lift'], neutral: false }
})
useProvidePageChrome(() => {
  const p = profile.value
  return p && { profile: true, background: p['--of-top'], surface: p['--of-lift'], muted: p['--of-muted'], edge: p['--of-bg'] }
})
const source = computed(() => route.path === '/friends' && typeof route.query.share === 'string' ? route.query.share : undefined)
const target = computed(() => {
  if (route.path !== '/friends') return
  const hash = parseReference(route.hash.slice(1))
  if (hash) return hash
  for (const kind of ['profile','playlist'] as const) {
    const id = route.query[kind]
    if (typeof id === 'string' && /^[\da-f]{32}$/.test(id)) return { kind, id }
  }
})
onMounted(() => void ensure())

</script>
<template>
  <div ref="parent" class="social-page" :class="{ 'social-expanded': !drawer }">
    <SocialPanel v-if="social" ref="panel" @drawer="layout" @close="emit('close')" @heading="heading" :key="route.fullPath" :client="social" :source="source" :target="target" @palette="profile = $event" />
    <p v-else role="status">Abriendo Amigos…</p>
  </div>
</template>

<style>
#main:has(> .social-expanded) > :not(.social-page) {display:none}
.social-page:not(.social-expanded) {height:0}
:root .topbar .open-friends[aria-expanded=true] {background:var(--raised);color:var(--accent)}

:root.transparency-off[data-theme="glass"] .of-social.of-drawer,
:root.transparency-off[data-theme="glass"] .of-social.of-drawer .of-head {
  background:var(--of-drawer-end,var(--of-surface));-webkit-backdrop-filter:none;backdrop-filter:none
}

/* Profile pages reuse the sticky artist header and its glass controls. */
:root.page-chrome .app-shell.artist-chrome:has(.of-profile) {
  --profile-ink:#fff;--profile-line:#ffffff20;--profile-bar:80px;
  --text:var(--profile-ink);--text-strong:var(--profile-ink);
  --text-muted:var(--chrome-muted);--muted:var(--chrome-muted);--line:var(--profile-line);
  background:linear-gradient(160deg,var(--chrome-background),var(--chrome-edge) 78%);
  color:var(--profile-ink)
}
:root.page-chrome .app-shell.artist-chrome:has(.of-profile.of-bright) {--profile-ink:#000;--profile-line:#0002}
:root.page-chrome .artist-chrome:has(.of-profile) :is(.main-column,#main,.social-page,.of-social.of-profile) {background:transparent}
:root.page-chrome .artist-chrome:has(.of-profile) #main {max-width:none;padding:0}
:root.page-chrome .artist-chrome:has(.of-profile) .topbar {
  margin-bottom:calc(-1 * var(--profile-bar));height:var(--profile-bar);box-sizing:border-box;
  color:#fff;background:transparent;border-color:transparent;position:sticky;top:0;z-index:20
}
:root.page-chrome .artist-chrome:has(.of-profile) .topbar.topbar-scrolled {
  background:color-mix(in srgb,var(--chrome-background) 90%,transparent);border-color:var(--profile-line)
}
:root.page-chrome .artist-chrome:has(.of-profile) .topbar .topbar-artist-name {color:var(--profile-ink)}
:root.page-chrome .artist-chrome:has(.of-profile) .topbar .topbar-artist-play {background:var(--profile-ink);color:var(--chrome-edge)}
:root.page-chrome .artist-chrome:has(.of-profile) .topbar :is(.mobile-brand,.phone-inline,.search-field input) {color:white}
:root.page-chrome .artist-chrome:has(.of-profile) > .sidebar {
  background:color-mix(in srgb,var(--chrome-background) 62%,transparent);
  border-color:var(--profile-line);color:var(--profile-ink)
}
:root.page-chrome .artist-chrome:has(.of-profile) > :is(.player-bar,.mobile-nav).glass {
  color:var(--profile-ink);background:color-mix(in srgb,var(--chrome-surface) 90%,transparent);
  box-shadow:0 12px 40px #0002,inset 0 0 0 1px var(--profile-line)
}
:root.page-chrome.transparency-off .artist-chrome:has(.of-profile) > :is(.player-bar,.mobile-nav).glass,
:root.page-chrome.transparency-off .artist-chrome:has(.of-profile) .topbar.topbar-scrolled {background:var(--chrome-surface)}
:root.page-chrome .artist-chrome:has(.of-profile) :is(.sidebar,.mobile-nav) :is(a.current,a:hover) {
  color:var(--profile-ink);background:var(--chrome-surface);border-color:var(--profile-line)
}
:root.page-chrome .artist-chrome:has(.of-profile) :is(.brand,.collection-link,.now-playing-open,.now-playing-open strong,.transport button) {color:var(--profile-ink)}
:root.page-chrome .artist-chrome:has(.of-profile) .player-bar .icon-button.active {background:var(--profile-ink);color:var(--chrome-edge)}
:root.page-chrome .artist-chrome:has(.of-profile) .player-bar .seek-row {color:var(--chrome-muted)}
:root.page-chrome .social-page .of-social.of-profile {min-height:0;max-width:none}
/* Artist photography assumes light ink. A bright profile needs the opposite in the frame. */
:root[data-theme][data-mode].page-chrome .app-shell.artist-chrome:has(.of-bright) > .sidebar :is(.brand,.sidebar-empty p,.track-copy strong,.icon-button,.download-cover,.sidebar-empty button),
:root[data-theme][data-mode].page-chrome .app-shell.artist-chrome:has(.of-bright) > .player-bar :is(.play-button,.now-playing-open strong) {color:var(--profile-ink)}
:root[data-theme][data-mode].page-chrome .app-shell.artist-chrome:has(.of-bright) .topbar :is(.avatar,.topbar-back,.search-field,.import-top) {
  color:var(--profile-ink);background:rgb(255 255 255 / 88%);border-color:#0002
}
:root[data-theme][data-mode].page-chrome .app-shell.artist-chrome:has(.of-bright) .topbar .search-field :is(input,svg,.icon-button),
:root[data-theme][data-mode].page-chrome .app-shell.artist-chrome:has(.of-bright) .topbar .search-field input::placeholder {color:#353a41}
:root[data-theme="clay"][data-mode].page-chrome .app-shell.artist-chrome:has(.of-bright) .topbar :is(.avatar,.topbar-back,.import-top) {
  background-color:var(--clay-tint-raised);color:var(--clay-tint-text)
}
:root[data-theme="clay"][data-mode].page-chrome .app-shell.artist-chrome:has(.of-bright) .topbar .search-field {
  background:var(--clay-tint-well);border-color:var(--clay-tint-boundary)
}
:root.page-chrome .artist-chrome:has(.of-profile) .topbar .open-friends {display:none}
@media(max-width:760px),(pointer:coarse) and (max-height:500px) {
  :root.page-chrome .app-shell.artist-chrome:has(.of-profile) {--profile-bar:calc(60px + var(--safe-top,0px));--sidebar-w:0px}
  :root.page-chrome .artist-chrome:has(.of-profile) .topbar {grid-template-rows:auto;padding-block:var(--safe-top,0px) 0}
  :root.page-chrome .artist-chrome:has(.of-profile) .topbar .global-search {display:none}
  :root.page-chrome .artist-chrome:has(.of-profile) .topbar-left {min-width:0;gap:8px}
}
/* A full-width panel covers the mobile navigation too. Some WebKit compositors
   report backdrop-filter support but still show the sharp controls underneath. */
@media (max-width:408px) {
  :root[data-theme="glass"]:not(.transparency-off) .of-social.of-drawer:not(.of-native) {
    background:linear-gradient(160deg,color-mix(in srgb,var(--of-top,var(--of-surface)) 96%,transparent),
      var(--of-drawer-end,var(--of-surface)) 62%);
  }
  :root[data-theme="glass"] .of-social.of-drawer:not(.of-native) .of-head {
    margin-inline:-14px;padding-inline:14px
  }
}
/* The PWA has a second header and a floating navigation bar outside Amigos. */
@media (max-width: 580px) {
  .social-page .of-library :is(button, summary, input, select) {
    scroll-margin-block: 16px calc(92px + env(safe-area-inset-bottom, 0px));
  }
}
@media (max-width: 580px) and (max-height: 740px) {
  .social-page .of-social:has(.of-sharing) .of-head { margin-bottom: 4px; }
  .social-page .of-social .of-library.of-sharing { gap: 8px; }
  .social-page .of-sharing .of-audience legend { margin: 2px 0 8px; }
  .social-page .of-sharing .of-access-choice { min-height: 57px; padding-block: 6px; }
  .social-page .of-sharing .of-audience-summary { margin-top: 4px; }
  .social-page .of-sharing .of-extra > summary { padding-block: 8px; }
}
</style>
