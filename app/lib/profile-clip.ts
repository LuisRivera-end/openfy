import { watch } from 'vue'
import { clipSeconds } from '../../social/shared/anthem'

interface Pill {
  playing: boolean
  volume: number
  manualControl: number
  index: number
  queue: readonly { queueId?: string }[]
  toggle(): void
}

export function playProfileClip(player: Pill, source: string, start: number, done: (failed?: boolean) => void, progress?: (seconds: number) => void) {
  const audio = new Audio()
  const resume = player.playing
  if (resume) player.toggle()
  const control = player.manualControl
  const entry = player.queue[player.index]?.queueId
  let closed = false
  let held = false
  let revision = 0
  let tick: ReturnType<typeof setInterval> | undefined
  let timeout: ReturnType<typeof setTimeout> | undefined
  const observe = watch([() => player.playing, () => player.manualControl, () => player.queue[player.index]?.queueId], () => {
    // The pill may emit its own pause asynchronously after toggle().
    if (player.playing || player.manualControl !== control || player.queue[player.index]?.queueId !== entry) finish(false, false)
  }, { flush: 'sync' })
  function finish(failed = false, restore = true) {
    if (closed) return
    closed = true
    clearTimeout(timeout)
    clearInterval(tick)
    observe()
    audio.pause()
    audio.removeAttribute('src')
    audio.load()
    done(failed)
    if (restore && resume && !player.playing && player.manualControl === control && player.queue[player.index]?.queueId === entry) player.toggle()
  }
  audio.onerror = () => { if (!held && audio.error) finish(true) }
  audio.onended = () => { if (!held && audio.ended) finish() }
  audio.volume = Math.max(0, Math.min(1, player.volume))
  function update() {
    if (closed || held) return
    const elapsed = Math.max(0, audio.currentTime - start)
    progress?.(elapsed)
    if (elapsed >= clipSeconds) finish()
  }
  audio.ontimeupdate = update
  audio.onplaying = () => {
    if (closed || held) return
    clearTimeout(timeout)
    clearInterval(tick)
    tick = setInterval(update, 125)
    timeout = setTimeout(() => finish(), Math.max(0, start + clipSeconds - Math.max(start, audio.currentTime)) * 1000)
  }
  function scrub(cue?: number) {
    if (closed) return
    const own = ++revision
    clearTimeout(timeout)
    clearInterval(tick)
    held = true
    if (own > 1) audio.pause()
    if (cue === undefined) return
    held = false
    start = cue
    timeout = setTimeout(() => finish(true), 20000)
    try {
      audio.src = source + '#t=' + start + ',' + (start + clipSeconds)
      audio.currentTime = start
      void audio.play().catch(() => { if (own === revision) finish(true) })
    } catch { finish(true) }
  }
  scrub(start)
  return Object.assign(() => finish(), { scrub })
}
