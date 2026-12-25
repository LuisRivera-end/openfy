import { recordBrowserEvent } from '../lib/diagnostics-log'

const describe = (error: unknown) => {
  if (!(error instanceof Error)) return String(error)
  return `${error.name}: ${error.message} ${error.stack?.split('\n').slice(1, 4).join(' ') ?? ''}`
}

export default defineNuxtPlugin((nuxtApp) => {
  addEventListener('error', event => { if (event.message) recordBrowserEvent('E', 'Window', event.error ? describe(event.error) : event.message) })
  addEventListener('unhandledrejection', event => recordBrowserEvent('E', 'Promise', describe(event.reason)))
  nuxtApp.hook('vue:error', error => recordBrowserEvent('E', 'Vue', describe(error)))
  nuxtApp.hook('app:mounted', () => {
    const player = usePlayerStore(), library = useLibraryStore()
    watch(() => player.error, message => { if (message) recordBrowserEvent('W', 'Playback', message) })
    watch(() => library.error, message => { if (message) recordBrowserEvent('W', 'Library', message) })
  })
})
