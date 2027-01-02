import 'core-js/actual/url'
import 'core-js/actual/url-search-params'
import { background, connect } from './platform'
import { start } from '../windows/session'

declare const __send: (text: string) => void
// Kotlin renders the views and owns the protected store. This engine never holds a page or a browser process.
const receive = start(message => __send(JSON.stringify(message)), 'Android')
connect(async (message: Parameters<typeof receive>[0]) => {
  if (message.action === 'init' || message.action === 'visibility') {
    background(!message.foreground)
    Object.assign(globalThis, { __openfyReduced: message.reduced })
  }
  await receive(message)
})
