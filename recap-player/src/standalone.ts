import './styles/fonts-standalone.css'
import './styles/recap-cinema.css'
import { RECAP_BRIDGE_PROTOCOL } from './bridge/protocol'
import { createWebViewHostAdapter } from './bridge/webview-host'
import { mountRecapPlayer } from './engine/director'

const hostEl = document.getElementById('recap-root')
if (hostEl) {
  const adapter = createWebViewHostAdapter()
  const controller = mountRecapPlayer(hostEl, adapter)
  const unsubscribe = adapter.onHostMessage?.((msg) => {
    controller.receive(msg)
  })

  window.addEventListener(
    'pagehide',
    () => {
      unsubscribe?.()
      controller.dispose()
      adapter.dispose()
    },
    { once: true },
  )

  adapter.send({
    protocol: RECAP_BRIDGE_PROTOCOL,
    type: 'ready',
  })
}
