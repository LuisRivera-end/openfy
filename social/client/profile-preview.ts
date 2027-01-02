import { onBeforeUnmount, ref, watch } from 'vue'
import type { PreviewControl } from './host'
import type { SocialController } from './controller'
import { startOf, type Anthem } from '../shared/anthem'

export function useProfilePreview(client: SocialController) {
  const active = ref(false)
  const failure = ref('')
  const elapsed = ref(0)
  const dragging = ref(false)
  let close: PreviewControl | undefined
  function scrub(start?: number) {
    if (!active.value || !close?.scrub) return
    dragging.value = start === undefined
    elapsed.value = 0
    close.scrub(start)
  }
  let revision = 0
  function stop() {
    ++revision
    dragging.value = false
    elapsed.value = 0
    active.value = false
    const fn = close
    close = undefined
    fn?.()
  }
  function toggle(song: Anthem) {
    if (active.value) return stop()
    failure.value = ''
    const own = ++revision
    active.value = true
    elapsed.value = 0
    const end = (failed?: boolean) => {
      if (own !== revision) return
      active.value = false
      dragging.value = false
      close = undefined
      if (failed) failure.value = 'No se pudo escuchar el fragmento. Inténtalo de nuevo.'
    }
    try {
      if (!client.host.preview) return end(true)
      close = client.host.preview(song, startOf(song), end, seconds => {
        if (own === revision && !dragging.value && Number.isFinite(seconds)) elapsed.value = Math.max(0, seconds)
      })
    } catch { end(true) }
  }
  watch(() => [client.state.foreground, client.state.lost, client.state.me?.id], stop)
  onBeforeUnmount(stop)
  return { active, failure, toggle, stop, elapsed, dragging, scrub }
}
