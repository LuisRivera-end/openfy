// Test-only entry point for workerd. Production receives the original D1 binding.
import worker, { SocialLive as CoreLive } from '../social/service/worker'

function measured(db, totals) {
    function measure(result) {
      const { rows_read, rows_written, size_after } = result.meta
      totals.reads += rows_read
      totals.writes += rows_written
      totals.size = Math.max(totals.size, size_after || 0)
      return result
    }
    function statement(stmt) {
      return {
        stmt,
        bind(...args) { return statement(stmt.bind(...args)) },
        async all() { totals.queries++; return measure(await stmt.all()) },
      }
    }
    const SOCIAL = {
      prepare: sql => statement(db.prepare(sql)),
      async batch(items) {
        totals.queries++
        return (await db.batch(items.map(item => item.stmt))).map(measure)
      },
    }
    return SOCIAL
}

// Instrument the actual hibernation handlers, separate from the HTTP entry point.
// Elapsed time includes local D1 waits. It is not a Cloudflare invoice.
export class SocialLive extends CoreLive {
  constructor(ctx, env) {
    const totals = { queries: 0, reads: 0, writes: 0, size: 0, messages: 0, requests: 0, elapsed: 0 }
    super(ctx, { ...env, SOCIAL: measured(env.SOCIAL, totals) })
    this.totals = totals
  }
  async measure(fn) {
    const start = Date.now()
    try { return await fn() }
    finally { this.totals.elapsed += Date.now() - start }
  }
  async fetch(req) {
    if (req.url === 'https://internal/metrics') return Response.json(this.totals)
    this.totals.requests++
    return this.measure(() => super.fetch(req))
  }
  webSocketMessage(ws, data) {
    this.totals.messages++
    return this.measure(() => super.webSocketMessage(ws, data))
  }
  webSocketClose(ws, code) { return this.measure(() => super.webSocketClose(ws, code)) }
}
export default {
  async fetch(request, env) {
    if (request.url === 'https://social.example.test/test-metrics')
      return env.LIVE.get(env.LIVE.idFromName('openfy-v1')).fetch('https://internal/metrics')
    // The event handlers run in this isolate and share the simulated clock.
    const time = Number(request.headers.get('x-fixture-time'))
    globalThis.socialTestNow = () => time || Date.now()
    const totals = { queries: 0, reads: 0, writes: 0, size: 0 }
    const SOCIAL = measured(env.SOCIAL, totals)
    const response = await worker.fetch(request, { ...env, SOCIAL })
    if (response.status === 101) return response
    response.headers.set('X-Local-D1', JSON.stringify(totals))
    return response
  },
}
