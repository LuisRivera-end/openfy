import { randomId } from '../shared/vault'

// All simultaneous tabs form a single web launch. A new launch starts once
// the last shared lock was released by the browser. Never store a login here.
const lock = 'openfy-social-run'
const signal = lock + '-change'
export class BrowserRun {
  private release?: () => void
  private listening = false
  constructor(private changed: () => void) {}
  private onChange = (event: StorageEvent) => {
    if (event.key === signal && event.storageArea === localStorage) this.changed()
  }
  async enter(previous = '') {
    if (!this.listening) {
      window.addEventListener('storage', this.onChange)
      this.listening = true
    }
    const locks = navigator.locks
    // Without cross-tab locks, retaining a private session is safer than ending
    // it by mistake. A manual stop and the account expiry remain available.
    if (!locks?.request) return previous || randomId()
    return locks.request(lock + '-startup', async () => {
      this.release?.()
      const first = await locks.request(lock, { ifAvailable: true }, acquired => !!acquired)
      const existing = localStorage.getItem(lock)
      const boot = !first && existing && /^[0-9a-f]{32}$/.test(existing) ? existing : randomId()
      localStorage.setItem(lock, boot)
      await new Promise<void>((resolve, reject) => {
        void locks.request(lock, { mode: 'shared' }, () => new Promise<void>(release => {
          this.release = release
          resolve()
        })).catch(reject)
      })
      return boot
    })
  }
  notify() { localStorage.setItem(signal, randomId()) }
  close() {
    if (this.listening) window.removeEventListener('storage', this.onChange)
    this.listening = false
    this.release?.()
    this.release = undefined
  }
}
