import { resolve } from 'node:path'
import { defineConfig, type Plugin } from 'vite'
import { renderIphonePage } from './src/iphone/render'

function prerenderIphoneGuide(): Plugin {
  return {
    name: 'openfy-prerender-iphone-guide',
    transformIndexHtml(html, ctx) {
      if (!html.includes('<!-- SSR_IPHONE_CONTENT -->')) return html
      const path = (ctx.path || ctx.filename || '').replaceAll('\\', '/')
      const lang = path.includes('/en/iphone/') ? 'en' : 'es'
      return html.replace('<!-- SSR_IPHONE_CONTENT -->', renderIphonePage(lang))
    }
  }
}

// One page per language. Both load the same script; the language comes from <html lang>.
export default defineConfig({
  root: import.meta.dirname,
  base: './',
  // Shared imports also use this config, so the site can build before Nuxt generates .nuxt/.
  tsconfig: './tsconfig.json',
  plugins: [prerenderIphoneGuide()],
  server: { port: 5180, fs: { allow: [resolve(import.meta.dirname, '..')] } },
  preview: { port: 5181 },
  build: {
    target: 'es2022',
    rollupOptions: {
      input: {
        es: resolve(import.meta.dirname, 'index.html'),
        en: resolve(import.meta.dirname, 'en/index.html'),
        iphoneEs: resolve(import.meta.dirname, 'iphone/index.html'),
        iphoneEn: resolve(import.meta.dirname, 'en/iphone/index.html')
      }
    }
  }
})
