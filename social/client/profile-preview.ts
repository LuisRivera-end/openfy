import { onBeforeUnmount, ref, watch } from 'vue'
import type { SocialController } from './controller'
import { startOf, type Anthem } from '../shared/anthem'

export function useProfilePreview(client: SocialController) {
  const active = ref(false)
  const failure = ref('')
  let close: (() => void) | undefined
  let revision = 0
  function stop() {
    ++revision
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
    const end = (failed?: boolean) => {
      if (own !== revision) return
      active.value = false
      close = undefined
      if (failed) failure.value = 'No se pudo escuchar el fragmento. Inténtalo de nuevo.'
    }
    try {
      if (!client.host.preview) return end(true)
      close = client.host.preview(song, startOf(song), end)
    } catch { end(true) }
  }
  watch(() => [client.state.foreground, client.state.lost, client.state.me?.id], stop)
  onBeforeUnmount(stop)
  return { active, failure, toggle, stop }
}
