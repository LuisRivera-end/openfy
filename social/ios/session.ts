import 'core-js/actual/url'
import 'core-js/actual/url-search-params'
// JavaScriptCore lacks the same web APIs as QuickJS. SocialRuntime.swift supplies the same host functions as SocialRuntime.kt.
import { background, connect } from '../android/platform'
import { start } from '../windows/session'

declare const __send: (text: string) => void
// SwiftUI renders the views and owns the protected store. This engine never holds a page or a browser process.
const receive = start(message => __send(JSON.stringify(message)), 'iPhone')
connect(async (message: Parameters<typeof receive>[0]) => {
  if (message.action === 'init' || message.action === 'visibility') {
    background(!message.foreground)
    Object.assign(globalThis, { __openfyReduced: message.reduced })
  }
  await receive(message)
})
