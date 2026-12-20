import {
  isHostMessage,
  type RecapArtworkSize,
  type RecapHostAdapter,
  type RecapHostToPlayerMessage,
  type RecapPlatform,
  type RecapPlayerToHostMessage,
} from './protocol'

interface ChromeWebViewBridge {
  postMessage(message: unknown): void
  addEventListener?(type: 'message', listener: (event: MessageEvent<unknown>) => void): void
  removeEventListener?(type: 'message', listener: (event: MessageEvent<unknown>) => void): void
}

interface AndroidRecapHost {
  postMessage(message: string): void
}

interface WebKitMessageHandler {
  postMessage(message: unknown): void
}

export interface OpenfyRecapWindowGlobal {
  receive(msg: unknown): boolean
}

declare global {
  interface Window {
    chrome?: {
      webview?: ChromeWebViewBridge
    }
    OpenfyRecapHost?: AndroidRecapHost
    webkit?: {
      messageHandlers?: {
        openfyRecap?: WebKitMessageHandler
      }
    }
    __OPENFY_RECAP__?: OpenfyRecapWindowGlobal
  }
}

export type WebViewTransportKind = 'webview2' | 'android' | 'ios' | 'none'

export function detectWebViewTransport(win: Window | undefined = typeof window !== 'undefined' ? window : undefined): WebViewTransportKind {
  if (!win) return 'none'
  if (win.chrome?.webview && typeof win.chrome.webview.postMessage === 'function') return 'webview2'
  if (win.OpenfyRecapHost && typeof win.OpenfyRecapHost.postMessage === 'function') return 'android'
  if (win.webkit?.messageHandlers?.openfyRecap && typeof win.webkit.messageHandlers.openfyRecap.postMessage === 'function') {
    return 'ios'
  }
  return 'none'
}

export function detectHostPlatform(transport: WebViewTransportKind = detectWebViewTransport()): RecapPlatform {
  if (transport === 'webview2') return 'windows'
  if (transport === 'android') return 'android'
  if (transport === 'ios') return 'ios'
  return 'web'
}

/** Resolves artwork requests onto the virtual host origin used by native WebViews. */
export function resolveVirtualArtworkUrl(raw: string, size: RecapArtworkSize, baseOrigin?: string): string {
  const source = raw.trim()
  if (!source) return ''
  const path = `/artwork?src=${encodeURIComponent(source)}&size=${size}`
  const origin = baseOrigin ?? (typeof window !== 'undefined' ? window.location.origin : '')
  if (!origin || origin === 'null') return path
  try {
    return new URL(path, origin).toString()
  } catch {
    return path
  }
}

function parseIncomingMessage(raw: unknown): RecapHostToPlayerMessage | null {
  let candidate: unknown = raw
  if (typeof candidate === 'string') {
    try {
      candidate = JSON.parse(candidate)
    } catch {
      return null
    }
  }
  return isHostMessage(candidate) ? candidate : null
}

function postToTransport(win: Window, transport: WebViewTransportKind, msg: RecapPlayerToHostMessage): void {
  if (transport === 'webview2') {
    win.chrome?.webview?.postMessage(JSON.stringify(msg))
    return
  }
  if (transport === 'android') {
    win.OpenfyRecapHost?.postMessage(JSON.stringify(msg))
    return
  }
  if (transport === 'ios') {
    win.webkit?.messageHandlers?.openfyRecap?.postMessage(msg)
  }
}

export interface WebViewHostAdapterOptions {
  baseOrigin?: string
}

export interface WebViewHostAdapter extends RecapHostAdapter {
  readonly transport: WebViewTransportKind
  readonly platform: RecapPlatform
  dispose(): void
}

/** Creates a RecapHostAdapter backed by WebView2, Android WebView, or WKWebView messaging. */
export function createWebViewHostAdapter(options: WebViewHostAdapterOptions = {}): WebViewHostAdapter {
  const win = typeof window !== 'undefined' ? window : undefined
  const transport = detectWebViewTransport(win)
  const platform = detectHostPlatform(transport)
  const listeners = new Set<(msg: RecapHostToPlayerMessage) => void>()
  const pendingMessages: RecapHostToPlayerMessage[] = []
  let disposed = false

  function dispatch(raw: unknown): boolean {
    if (disposed) return false
    const parsed = parseIncomingMessage(raw)
    if (!parsed) return false
    if (listeners.size === 0) {
      pendingMessages.push(parsed)
      return true
    }
    for (const listener of listeners) listener(parsed)
    return true
  }

  const onWebViewMessage = (event: MessageEvent<unknown>) => {
    dispatch(event.data)
  }

  if (win) {
    win.__OPENFY_RECAP__ = { receive: dispatch }
    win.chrome?.webview?.addEventListener?.('message', onWebViewMessage)
  }

  return {
    transport,
    platform,
    send(msg) {
      if (disposed || !win) return
      postToTransport(win, transport, msg)
    },
    resolveArtworkUrl(raw, size) {
      return resolveVirtualArtworkUrl(raw, size, options.baseOrigin)
    },
    onHostMessage(cb) {
      listeners.add(cb)
      if (pendingMessages.length > 0) {
        const queued = pendingMessages.splice(0, pendingMessages.length)
        for (const msg of queued) {
          for (const listener of listeners) listener(msg)
        }
      }
      return () => {
        listeners.delete(cb)
      }
    },
    dispose() {
      disposed = true
      listeners.clear()
      pendingMessages.length = 0
      if (win) {
        win.chrome?.webview?.removeEventListener?.('message', onWebViewMessage)
        if (win.__OPENFY_RECAP__?.receive === dispatch) {
          delete win.__OPENFY_RECAP__
        }
      }
    },
  }
}
