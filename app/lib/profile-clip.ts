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

export function playProfileClip(player: Pill, source: string, start: number, done: (failed?: boolean) => void) {
  const audio = new Audio()
  const resume = player.playing
  if (resume) player.toggle()
  const control = player.manualControl
  const entry = player.queue[player.index]?.queueId
  let closed = false
  let timeout = setTimeout(() => finish(true), 20000)
  const observe = watch([() => player.playing, () => player.manualControl, () => player.queue[player.index]?.queueId], () => {
    // The pill may emit its own pause asynchronously after toggle().
    if (player.playing || player.manualControl !== control || player.queue[player.index]?.queueId !== entry) finish(false, false)
  }, { flush: 'sync' })
  function finish(failed = false, restore = true) {
    if (closed) return
    closed = true
    clearTimeout(timeout)
    observe()
    audio.pause()
    audio.removeAttribute('src')
    audio.load()
    done(failed)
    if (restore && resume && !player.playing && player.manualControl === control && player.queue[player.index]?.queueId === entry) player.toggle()
  }
  audio.onerror = () => finish(true)
  audio.onended = () => finish()
  audio.volume = Math.max(0, Math.min(1, player.volume))
  audio.onplaying = () => {
    if (closed) return
    clearTimeout(timeout)
    timeout = setTimeout(() => finish(), Math.max(0, start + clipSeconds - Math.max(start, audio.currentTime)) * 1000)
  }
  audio.ontimeupdate = () => { if (audio.currentTime >= start + clipSeconds) finish() }
  audio.src = source + '#t=' + start + ',' + (start + clipSeconds)
  audio.currentTime = start
  void audio.play().catch(() => finish(true))
  return () => finish()
}
