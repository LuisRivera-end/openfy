import 'core-js/actual/url'
import 'core-js/actual/url-search-params'
import { background, connect } from '../android/platform'
import { start } from '../windows/session'

declare const __send: (text: string) => void
// Swift renders the views and owns the protected store, as Kotlin does on Android. The engine is JavaScriptCore.
const receive = start(message => __send(JSON.stringify(message)), 'Mac')
connect(async (message: Parameters<typeof receive>[0]) => {
  if (message.action === 'init' || message.action === 'visibility') {
    background(!message.foreground)
    if (message.reduced !== undefined) Object.assign(globalThis, { __openfyReduced: message.reduced })
  }
  await receive(message)
})
