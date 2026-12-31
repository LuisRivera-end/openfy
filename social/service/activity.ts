import { portableSong } from '../shared/catalog'
import { ACTIVITY_BUDGET, presenceWindow, activePrivate, activityPace, DAY, PRESENCE_MS, restartEnds, SIX_HOURS } from '../shared/policy'
import { clearActivity, deviceKey, save, saveDevice, strictId, type Activity, type Identified } from './model'
import { ApiError, conflict, quota, requireThat } from './storage'

export function status(ctx: Identified) {
  const { account: a, now, device } = ctx
  const hidden = activePrivate(a.privateSession, now)
  return { epoch: a.epoch, privateUntil: hidden ? a.privateSession!.until : 0, now,
    enabled: device.enabled, sequence: device.sequence, mayShowDiscord: !hidden && device.enabled,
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
      tx.put('activity:' + a.id, previous, { owner: a.id, expires: previous.last.at + DAY })
    } else clearActivity(tx, a)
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
  if (body.epoch !== a.epoch || body.boot !== device.boot || body.sequence <= device.sequence ||
      !device.enabled || activePrivate(a.privateSession, now)) return { ...status(ctx), ignored: true }
  const key = 'activity:' + a.id
  const prev = await tx.get<Activity>(key)
  const day = Math.floor(now / DAY)
  // A reservation covers the counter, device and activity indexes. Read-only polls
  // stay free of writes. Keep the remaining daily capacity for user-initiated actions.
  const track = portableSong(body.song)
  const playing = !!track && body.playing === true
  const lifetime = body.events === 1 && playing ? presenceWindow(track.duration, body.position) : PRESENCE_MS
  const changesLast = body.playing === true && body.event && body.event !== prev?.event && a.privacy.last.audience !== 'onlyMe'
  const cost = !changesLast && prev?.last && prev.last.at + DAY > now + lifetime ? 3 : 5
  let used: number
  try { used = await quota(tx.db, 'activity:' + day, ACTIVITY_BUDGET, cost, (day + 2) * DAY) }
  catch (e) {
    if (!(e instanceof ApiError && e.code === 'quota')) throw e
    // Reserve the last write for hiding the previous selection, including
    // a pause or a transition to a local file at the daily cutoff.
    if (prev?.device === device.id && prev.onlineUntil > now) {
      prev.onlineUntil = 0
      delete prev.now
      tx.rewrite(key, prev)
    }
    return { ...status(ctx), ignored: true, ...activityPace(ACTIVITY_BUDGET), pausedUntil: (day + 1) * DAY }
  }
  device.sequence = body.sequence
  tx.rewrite(deviceKey(device), device)
  // A heartbeat, an automatic change or a preload must never steal the active player.
  if (prev && prev.onlineUntil > now && prev.device !== device.id && body.manual !== true)
    return { ...status(ctx), ...activityPace(used), ignored: true }
  const event = typeof body.event === 'string' ? strictId(body.event) : undefined
  const publishLast = a.privacy.last.audience !== 'onlyMe'
  const last = publishLast && prev?.last && prev.last.at + DAY > now ? prev.last : undefined
  const record: Activity = { owner: a.id, device: device.id, onlineUntil: body.online === false ? 0 : now + lifetime,
    now: playing && a.privacy.now.audience !== 'onlyMe' ? track : undefined,
    last: publishLast && playing && event && prev?.event !== event ? { at: now, song: track } : last,
    // A preloaded queue entry has not played yet. Preserve the last actual event until audio starts.
    event: playing && event ? event : prev?.event }
  const lastExpiry = (record.last?.at ?? 0) + DAY
  if (prev?.last && record.last === prev.last && lastExpiry > now + lifetime) tx.rewrite(key, record)
  else tx.put(key, record, { owner: a.id, expires: Math.max(now + lifetime, lastExpiry) })
  return { ...status(ctx), ...activityPace(used) }
}
