import metadata from './package.json'
import tailwindcss from '@tailwindcss/vite'

export default defineNuxtConfig({
  compatibilityDate: '2026-11-11',
  ssr: false,
  spaLoadingTemplate: 'spa-loading-template.html',
  ...(process.env.OPENFY_BUILD_DIR ? { buildDir: process.env.OPENFY_BUILD_DIR } : {}),
  runtimeConfig: { public: { release: { version: metadata.version, build: Number(process.env.OPENFY_BUILD || 1) } } },
  devtools: { enabled: false },
  modules: ['@pinia/nuxt', '@vite-pwa/nuxt'],
  // Theme layers load after main.css; each one only applies under its own data-theme.
  css: ['~/assets/main.css', '~/assets/themes/classic-light.css', '~/assets/themes/lilac-glass.css'],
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
  try { var t = localStorage.getItem('openfy-theme'), m = localStorage.getItem('openfy-theme-mode'), x = localStorage.getItem('openfy-transparency'); if (t === 'lilac-glass') theme = t; if (m === 'light' || m === 'dark') mode = m; if (x === 'on' || x === 'off') transparency = x } catch {}
  var systemDark = matchMedia('(prefers-color-scheme: dark)').matches, reduced = matchMedia('(prefers-reduced-transparency: reduce)').matches;
  var resolved = mode === 'system' ? (systemDark ? 'dark' : 'light') : mode;
  if (theme !== 'classic' || resolved !== 'dark') { root.dataset.theme = theme; root.dataset.mode = resolved; }
  if (theme === 'classic' || theme === 'lilac-glass') root.dataset.surface = 'liquid';
  root.classList.toggle('transparency-off', transparency === 'off' || (transparency === 'default' && reduced));
  var color = theme === 'lilac-glass' ? (resolved === 'light' ? '#f5f2fa' : '#110e18') : (resolved === 'light' ? '#f5f5f7' : '#09090b');
  // The static metas are emitted after this script, so create them here: the first one of each name is the one browsers read.
  var meta = function (name, value) { var tag = document.querySelector('meta[name="' + name + '"]'); if (!tag) { tag = document.createElement('meta'); tag.setAttribute('name', name); document.head.appendChild(tag) } tag.setAttribute('content', value) };
  meta('theme-color', color); meta('color-scheme', resolved);
  meta('apple-mobile-web-app-status-bar-style', resolved === 'light' ? 'default' : 'black-translucent');
  // Once parsed, drop the static copies so a single meta of each name remains.
  document.addEventListener('DOMContentLoaded', function () { ['theme-color', 'color-scheme', 'apple-mobile-web-app-status-bar-style'].forEach(function (name) { var tags = document.querySelectorAll('meta[name="' + name + '"]'); for (var i = 1; i < tags.length; i++) tags[i].remove() }) });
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
    strategies: 'injectManifest',
    srcDir: 'service-worker',
    filename: 'sw.ts',
    registerType: 'prompt',
    client: { installPrompt: false },
    manifest: {
      name: 'Openfy', short_name: 'Openfy', lang: 'es',
      description: 'Tu música, contigo.',
      theme_color: '#09090b', background_color: '#09090b',
      display: 'standalone', start_url: '/', scope: '/',
      icons: [
        { src: '/icons/icon-192.png', sizes: '192x192', type: 'image/png' },
        { src: '/icons/icon-512.png', sizes: '512x512', type: 'image/png', purpose: 'any' },
        { src: '/icons/icon-1024.png', sizes: '1024x1024', type: 'image/png', purpose: 'any' },
        { src: '/icons/maskable-512.png', sizes: '512x512', type: 'image/png', purpose: 'maskable' },
      ],
    },
    injectManifest: {
      buildPlugins: { vite: [{ name: 'openfy-sw-release', config: () => ({ define: { __OPENFY_RELEASE__: JSON.stringify(metadata.version + '+' + (process.env.OPENFY_BUILD || 1)) } }) }] },
      globPatterns: ['**/*.{js,css,html,png,svg,ico,webmanifest}'],
      maximumFileSizeToCacheInBytes: 4 * 1024 * 1024,
    },
    devOptions: { enabled: false },
  },
})
