import { onScopeDispose } from 'vue'

// A shader can still be waiting for KHR_parallel_shader_compile when the
// window closes. Wake the waiter after abort so its finally block can run.
const polls = new Map<number, () => void>()
export function schedulePoll(resume: () => void, delay: number) {
  const id = window.setTimeout(() => {
    polls.delete(id)
    resume()
  }, delay)
  polls.set(id, resume)
  return id
}

export function finishPolls() {
  for (const [id, resume] of polls) {
    window.clearTimeout(id)
    resume()
  }
  polls.clear()
}

// The web appearance store normally lives for the entire document. In a
// WKWebView its Pinia scope ends on dispose, before the document goes away.
export function mediaQuery(query: string) {
  const media = window.matchMedia(query)
  return {
    get matches() { return media.matches },
    addEventListener(type: 'change', listener: (event: MediaQueryListEvent) => void) {
      media.addEventListener(type, listener)
      onScopeDispose(() => media.removeEventListener(type, listener))
    },
  }
}

export const appearanceWindow = {
  get openfyStorage() { return (window as Window & { openfyStorage?: Partial<Storage> }).openfyStorage },
  addEventListener(type: 'storage', listener: (event: StorageEvent) => void) {
    window.addEventListener(type, listener)
    onScopeDispose(() => window.removeEventListener(type, listener))
  },
}
