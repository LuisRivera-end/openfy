import { readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import metadata from './package.json'
import logosData from './shared/branding/logos.json'
import fontsData from './shared/fonts/catalog.json'
import tailwindcss from '@tailwindcss/vite'

interface ThemeBootConfig {
  id: string
  modes: ('light' | 'dark')[]
  surface?: string
  tokens: Partial<Record<'light' | 'dark', { bg?: string }>>
  platforms?: { web?: Partial<Record<'light' | 'dark', { bg?: string }>> }
}

const themesDir = fileURLToPath(new URL('./shared/themes', import.meta.url))
const themeDefinitions = readdirSync(themesDir)
  .filter(file => file.endsWith('.json'))
  .sort()
  .map(file => JSON.parse(readFileSync(join(themesDir, file), 'utf8')) as ThemeBootConfig)
const themeRegistry = Object.fromEntries(
  themeDefinitions.map(theme => [theme.id, { modes: theme.modes }]),
)
const liquidThemes = themeDefinitions.filter(theme => theme.surface === 'liquid').map(theme => theme.id)
const themeColors = Object.fromEntries(
  themeDefinitions.map((theme) => {
    const pick = (wanted: 'light' | 'dark') => {
      const mode = theme.tokens[wanted] ? wanted : theme.modes[0]!
      return (theme.platforms?.web?.[mode]?.bg ?? theme.tokens[mode]?.bg ?? '#09090b').toLowerCase()
    }
    return [theme.id, { light: pick('light'), dark: pick('dark') }]
  }),
)

const webFontStacks = Object.fromEntries(
  fontsData.fonts.filter(f => typeof f.web === 'string' && f.web).map(f => [f.id, f.web!]),
)
const officialLogos = Object.fromEntries(
  logosData.logos.map(l => [l.id, { hasLight: Boolean(l.lightBg && l.lightAccent), themeIds: l.themeIds }]),
)

export default defineNuxtConfig({
  compatibilityDate: '2026-11-11',
  ssr: false,
  spaLoadingTemplate: 'spa-loading-template.html',
  ...(process.env.OPENFY_BUILD_DIR ? { buildDir: process.env.OPENFY_BUILD_DIR } : {}),
  runtimeConfig: { public: { socialOrigin: '', release: { version: metadata.version, stage: 'openfyStage' in metadata && metadata.openfyStage === 'pre-release' ? 'pre-release' : '', channel: "openfyChannel" in metadata && metadata.openfyChannel === "beta" ? "beta" : "stable", build: Number(process.env.OPENFY_BUILD || 1) } } },
  devtools: { enabled: false },
  modules: ['@pinia/nuxt', '@vite-pwa/nuxt'],
  // Theme layers load after main.css; each one only applies under its own data-theme.
  css: ['~/assets/main.css', '~/assets/themes/classic-light.css', '~/assets/themes/glass.css', '~/assets/themes/clay.css', '~/assets/themes/clay-font.css', '~/assets/themes/minimal.css'],
  vite: { plugins: [tailwindcss()] },
  app: {
    // Page transitions; main.css limits the visible animation to the phone layout (iOS-style push and tab fade).
    viewTransition: true,
    head: {
      title: 'Openfy · Tu música, contigo',
      htmlAttrs: { lang: 'es-MX' },
      // Runs before first paint. Same rules as app/stores/appearance.ts and app/stores/locale.ts.
      script: [{ innerHTML: `try {
  var prefLocale = localStorage.getItem('openfy-locale');
  var lang = 'es-MX';
  if (prefLocale === 'es-MX' || prefLocale === 'en-US') { lang = prefLocale }
  else {
    var langs = (navigator.languages && navigator.languages.length ? navigator.languages : [navigator.language || '']);
    for (var li = 0; li < langs.length; li++) {
      var tag = String(langs[li] || '').trim().toLowerCase();
      if (!tag) continue;
      if (tag === 'en' || tag.indexOf('en-') === 0 || tag.indexOf('en_') === 0) { lang = 'en-US'; break }
      if (tag === 'es' || tag.indexOf('es-') === 0 || tag.indexOf('es_') === 0) { lang = 'es-MX'; break }
    }
  }
  document.documentElement.lang = lang;
} catch {}
try { if (localStorage.getItem('openfy-motion') === 'off') document.documentElement.classList.add('reduce-motion') } catch {}
try {
  var motionUi = localStorage.getItem('openfy-motion-ui') !== 'off';
  var osReduced = matchMedia('(prefers-reduced-motion: reduce)').matches;
  document.documentElement.dataset.motionUi = (motionUi && !osReduced) ? 'on' : 'off';
} catch {}
try {
  var root = document.documentElement, theme = 'classic', mode = 'system', transparency = 'default';
  var themeRegistry = ${JSON.stringify(themeRegistry)};
  var liquidThemes = ${JSON.stringify(liquidThemes)};
  var themeColors = ${JSON.stringify(themeColors)};
  var legacyThemes = { 'lilac-glass': 'glass', 'lilac-clay': 'clay', 'lilac-minimal': 'minimal' };
  try { var t = localStorage.getItem('openfy-theme'), m = localStorage.getItem('openfy-theme-mode'), x = localStorage.getItem('openfy-transparency'); if (t && legacyThemes[t]) t = legacyThemes[t]; if (t && Object.prototype.hasOwnProperty.call(themeRegistry, t)) theme = t; if (m === 'light' || m === 'dark') mode = m; if (x === 'on' || x === 'off') transparency = x } catch {}
  var systemDark = matchMedia('(prefers-color-scheme: dark)').matches, reduced = matchMedia('(prefers-reduced-transparency: reduce)').matches;
  var supportedModes = themeRegistry[theme].modes;
  var wantedMode = mode === 'system' ? (systemDark ? 'dark' : 'light') : mode;
  var resolved = supportedModes.length === 1 ? supportedModes[0] : (supportedModes.indexOf(wantedMode) !== -1 ? wantedMode : supportedModes[0]);
  if (theme !== 'classic' || resolved !== 'dark') { root.dataset.theme = theme; root.dataset.mode = resolved; }
  if (liquidThemes.indexOf(theme) !== -1) root.dataset.surface = 'liquid';
  root.classList.toggle('transparency-off', transparency === 'off' || (transparency === 'default' && reduced));
  var color = (themeColors[theme] && themeColors[theme][resolved]) || (resolved === 'light' ? '#f5f5f7' : '#09090b');
  // A recoloured style (app/stores/appearance.ts applyPalette) caches its CSS for both modes; apply it before first paint.
  try {
    var cached = JSON.parse(localStorage.getItem('openfy-theme-palette') || 'null');
    if (cached && cached.theme === theme && cached[resolved] && typeof cached[resolved].css === 'string') {
      var paletteTag = document.createElement('style'); paletteTag.id = 'openfy-palette'; paletteTag.textContent = cached[resolved].css;
      document.head.appendChild(paletteTag);
      if (/^#[0-9a-f]{6}$/i.test(cached[resolved].bg)) color = cached[resolved].bg;
    }
  } catch {}
  // The static metas are emitted after this script, so create them here: the first one of each name is the one browsers read.
  var meta = function (name, value) { var tag = document.querySelector('meta[name="' + name + '"]'); if (!tag) { tag = document.createElement('meta'); tag.setAttribute('name', name); document.head.appendChild(tag) } tag.setAttribute('content', value) };
  meta('theme-color', color); meta('color-scheme', resolved);
  meta('apple-mobile-web-app-status-bar-style', resolved === 'light' ? 'default' : 'black-translucent');

  var fontStacks = ${JSON.stringify(webFontStacks)};
  var savedFont = null;
  try { savedFont = localStorage.getItem('openfy-font') } catch {}
  var isCustomFont = !!(savedFont && /^custom:[a-f0-9]{16}$/.test(savedFont));
  var knownFont = !!savedFont && Object.prototype.hasOwnProperty.call(fontStacks, savedFont);
  root.dataset.fontPreset = knownFont ? savedFont : (isCustomFont ? 'user' : 'openfy');
  if (knownFont) { root.style.setProperty('--font-sans', fontStacks[savedFont]) }

  var officialLogos = ${JSON.stringify(officialLogos)};
  var savedLogo = 'auto', customLogo = null;
  try { savedLogo = localStorage.getItem('openfy-logo') || 'auto'; customLogo = localStorage.getItem('openfy-logo-custom') } catch {}
  var isCustomLogo = savedLogo === 'custom' && customLogo && customLogo.indexOf('data:image/') === 0;
  var officialId = 'classic';
  if (!isCustomLogo) {
    if (savedLogo !== 'auto' && savedLogo !== 'custom' && officialLogos[savedLogo]) { officialId = savedLogo }
    else {
      for (var oid in officialLogos) { if (officialLogos[oid].themeIds.indexOf(theme) !== -1) { officialId = oid; break } }
    }
  }
  var useLight = !isCustomLogo && resolved === 'light' && officialLogos[officialId] && officialLogos[officialId].hasLight;
  var faviconHref = isCustomLogo ? customLogo : (officialId === 'classic' ? '/icons/openfy.svg' : '/icons/' + (useLight ? officialId + '-light' : officialId) + '/openfy.svg');
  if (!isCustomLogo && officialId !== 'classic') {
    try { var colorLogo = JSON.parse(localStorage.getItem('openfy-logo-color') || 'null'); if (colorLogo && colorLogo.theme === theme && colorLogo.mode === resolved && typeof colorLogo.url === 'string' && colorLogo.url.indexOf('data:image/svg+xml') === 0) faviconHref = colorLogo.url } catch {}
  }
  window.__openfyBootLogo = faviconHref;
  window.__openfyBootLogoCustom = !!isCustomLogo;
  var iconTag = document.querySelector('link[rel="icon"]');
  if (!iconTag) { iconTag = document.createElement('link'); iconTag.setAttribute('rel', 'icon'); document.head.appendChild(iconTag) }
  iconTag.setAttribute('type', isCustomLogo ? 'image/png' : 'image/svg+xml');
  if (!isCustomLogo) iconTag.setAttribute('sizes', 'any');
  iconTag.setAttribute('href', faviconHref);
  try {
    var sec = location.protocol === 'https:' ? '; Secure' : '';
    document.cookie = 'openfy-logo=' + encodeURIComponent(isCustomLogo ? 'classic' : officialId) + '; Path=/; Max-Age=315360000; SameSite=Lax' + sec;
  } catch {}

  // Once parsed, drop the static copies so a single meta/icon of each name remains.
  document.addEventListener('DOMContentLoaded', function () {
    ['theme-color', 'color-scheme', 'apple-mobile-web-app-status-bar-style'].forEach(function (name) { var tags = document.querySelectorAll('meta[name="' + name + '"]'); for (var i = 1; i < tags.length; i++) tags[i].remove() });
    var icons = document.querySelectorAll('link[rel="icon"]');
    for (var i = 1; i < icons.length; i++) icons[i].remove();
    var baseApple = (isCustomLogo || officialId === 'classic') ? '/icons' : '/icons/' + officialId;
    var appleLinks = document.querySelectorAll('link[rel="apple-touch-icon"]');
    for (var a = 0; a < appleLinks.length; a++) {
      if (isCustomLogo) { appleLinks[a].setAttribute('href', customLogo); continue }
      var sz = appleLinks[a].getAttribute('sizes') || '';
      appleLinks[a].setAttribute('href', sz && sz !== '1024x1024' ? baseApple + '/apple-touch-icon-' + sz.split('x')[0] + '.png' : baseApple + '/apple-touch-icon.png');
    }
  });
} catch {}` }],
      meta: [
        { name: 'theme-color', content: '#09090b' },
        // Openfy is dark by design; declaring it before the CSS loads keeps Safari's Adaptive Dark Mode away.
        { name: 'color-scheme', content: 'dark' },
        { name: 'apple-mobile-web-app-capable', content: 'yes' },
        { name: 'apple-mobile-web-app-status-bar-style', content: 'black-translucent' },
        { name: 'viewport', content: 'width=device-width, initial-scale=1, viewport-fit=cover' },
        { name: 'description', content: 'Tu biblioteca musical personal, dentro y fuera de casa.' },
      ],
      link: [
        { rel: 'manifest', href: '/manifest.webmanifest', crossorigin: 'use-credentials' },
        { rel: 'icon', type: 'image/svg+xml', sizes: 'any', href: '/icons/openfy.svg' },
        { rel: 'apple-touch-icon', sizes: '1024x1024', href: '/icons/apple-touch-icon.png' },
        ...[120, 152, 167, 180].map(size => ({
          rel: 'apple-touch-icon' as const, sizes: `${size}x${size}`, href: `/icons/apple-touch-icon-${size}.png`,
        })),
      ],
    },
  },
  nitro: {
    preset: 'node-server',
    ...(process.env.OPENFY_BUILD_OUTPUT ? { output: { dir: process.env.OPENFY_BUILD_OUTPUT } } : {}),
    prerender: { routes: ['/'] },
    externals: {
      external: ['better-sqlite3', 'ffmpeg-static', 'sharp'],
      traceInclude: ['node_modules/ffmpeg-static/ffmpeg.exe', 'node_modules/ffmpeg-static/ffmpeg'],
    },
  },
  pwa: {
    strategies: 'buildSW',
    registerType: 'prompt',
    client: { installPrompt: false },
    manifest: false,
    buildSW: {
      swSrc: '~/service-worker/sw.ts',
      // workbox-build v2 ignores a `define` from plugin config, so the release id is substituted in the source.
      // The lookbehind keeps the `declare const __OPENFY_RELEASE__` line intact for TypeScript.
      plugins: () => [{
        name: 'openfy-sw-release',
        enforce: 'pre',
        transform(code: string, id: string) {
          if (!id.includes('service-worker')) return null
          return code.replace(/(?<!const\s)__OPENFY_RELEASE__/g, JSON.stringify(metadata.version + '+' + (process.env.OPENFY_BUILD || 1)))
        },
      }],
      globPatterns: ['**/*.{js,css,html,png,svg,ico}', '**/rubik-latin-wght*.ttf', '**/anton-latin-400-normal*.woff2', 'scenes/*.webp'],
    },
    devOptions: { enabled: false },
  },
})
