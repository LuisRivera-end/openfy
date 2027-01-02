import { portableSong } from '../shared/catalog'
import { ACTIVITY_BUDGET, presenceWindow, activePrivate, activityPace, DAY, PRESENCE_MS, restartEnds, SIX_HOURS } from '../shared/policy'
import { clearActivity, retention, save, saveDevice, sequenceOf, strictId, type Activity, type Identified } from './model'
import { ApiError, conflict, quota, requireThat } from './storage'

export async function status(ctx: Identified, sequence?: number) {
  const { account: a, now, device } = ctx
  const hidden = activePrivate(a.privateSession, now)
  sequence ??= sequenceOf(device, await ctx.tx.peek<Activity>('activity:' + a.id))
  return { epoch: a.epoch, privateUntil: hidden ? a.privateSession!.until : 0, now,
    enabled: device.enabled, sequence, mayShowDiscord: !hidden && device.enabled,
    renewBy: now + 65_000, version: a.version, libraryRev: a.libraryRev, mode: a.mode }
}
export async function changePrivate(ctx: Identified) {
  const { account: a, body, device, tx, now } = ctx
  requireThat(typeof body.enabled === 'boolean')
  if (body.epoch !== a.epoch) throw conflict()
  if (body.enabled === true) {
    a.privateSession = { origin: device.id, boot: device.boot, until: now + SIX_HOURS }
    const previous = await tx.get<Activity>('activity:' + a.id)
    if (previous?.last) {
      delete previous.now
      previous.onlineUntil = 0
      tx.put('activity:' + a.id, previous, { owner: a.id, expires: retention(previous.last.at + DAY) })
    } else await clearActivity(tx, a)
  } else delete a.privateSession
  a.epoch++
  save(tx, a)
  return status(ctx)
}
export async function activity(ctx: Identified) {
  const { account: a, body, device, tx, now, action } = ctx
  if (action === 'start') {
    const boot = strictId(body.boot)
    // An old process cannot end the newer session by retrying its old launch event.
    if (body.previous !== undefined && device.boot !== body.previous && device.boot !== boot) throw conflict()
    if (device.boot !== boot) {
      if (restartEnds(a.privateSession, device.id, boot)) {
        delete a.privateSession
        a.epoch++
        save(tx, a)
      }
      device.boot = boot
      device.sequence = 0
      saveDevice(tx, device)
    }
    return status(ctx)
  }
  if (action === 'status') return status(ctx)
  requireThat(typeof body.sequence === 'number' && Number.isSafeInteger(body.sequence) && body.sequence > 0)
  const key = 'activity:' + a.id
  const prev = await tx.get<Activity>(key)
  const seen = sequenceOf(device, prev)
  if (body.epoch !== a.epoch || body.boot !== device.boot || body.sequence <= seen ||
      !device.enabled || activePrivate(a.privateSession, now)) return { ...await status(ctx, seen), ignored: true }
  const day = Math.floor(now / DAY)
  const marks: Activity['marks'] = { [device.id]: [device.boot, body.sequence] }
  for (const [id, mark] of Object.entries(prev?.marks ?? {})) if (id !== device.id && a.devices.includes(id)) marks[id] = mark
  const state = await status(ctx, body.sequence)
  const track = portableSong(body.song)
  const playing = !!track && body.playing === true
  const lifetime = body.events === 1 && playing ? presenceWindow(track.duration, body.position) : PRESENCE_MS
  // A heartbeat, an automatic change or a preload must never steal the active player.
  const busy = !!prev && prev.onlineUntil > now && prev.device !== device.id && body.manual !== true
  const event = typeof body.event === 'string' ? strictId(body.event) : undefined
  const publishLast = a.privacy.last.audience !== 'onlyMe'
  const last = publishLast && prev?.last && prev.last.at + DAY > now ? prev.last : undefined
  const record: Activity = busy ? { ...prev, marks } : { owner: a.id, device: device.id, onlineUntil: body.online === false ? 0 : now + lifetime,
    now: playing && a.privacy.now.audience !== 'onlyMe' ? track : undefined,
    last: publishLast && playing && event && prev?.event !== event ? { at: now, song: track } : last,
    // A preloaded queue entry has not played yet. Preserve the last actual event until audio starts.
    event: playing && event ? event : prev?.event, marks }
  const expires = retention(Math.max(now + PRESENCE_MS, record.onlineUntil, (record.last?.at ?? 0) + DAY))
  // A reservation covers the counter and the activity row, plus its indexes when they
  // move. Keep the remaining daily capacity for user-initiated actions.
  const cost = !prev ? 4 : tx.expiry(key) === expires ? 2 : 3
  let used: number
  try { used = await quota(tx.db, 'activity:' + day, ACTIVITY_BUDGET, cost, (day + 2) * DAY) }
  catch (e) {
    if (!(e instanceof ApiError && e.code === 'quota')) throw e
    // Reserve the last write for hiding the previous selection, including
    // a pause or a transition to a local file at the daily cutoff.
    if (prev?.device === device.id && prev.onlineUntil > now) {
      prev.onlineUntil = 0
      delete prev.now
      tx.rewrite(key, { ...prev, marks })
    }
    return { ...state, ignored: true, ...activityPace(ACTIVITY_BUDGET), pausedUntil: (day + 1) * DAY }
  }
  tx.put(key, record, { owner: a.id, expires })
  return { ...state, ...activityPace(used), ...(busy && { ignored: true }) }
}
