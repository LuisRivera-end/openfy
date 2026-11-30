export default defineNuxtPlugin(() => {
  const localeStore = useLocaleStore()
  const baseFetch = globalThis.$fetch
  if (!baseFetch) return

  globalThis.$fetch = baseFetch.create({
    onRequest({ options }) {
      const headers = new Headers(options.headers as HeadersInit | undefined)
      if (!headers.has('x-openfy-locale')) {
        headers.set('x-openfy-locale', localeStore.resolvedLocale)
      }
      options.headers = headers
    },
  })
})
