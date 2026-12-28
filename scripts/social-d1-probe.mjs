// Test-only entry point for workerd. Production receives the original D1 binding.
import worker from '../social/service/worker'

export default {
  async fetch(request, env) {
    const time = Number(request.headers.get('x-fixture-time')) || Date.now()
    globalThis.socialTestNow = () => time
    const db = env.SOCIAL
    const totals = { queries: 0, reads: 0, writes: 0, size: 0 }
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
    const response = await worker.fetch(request, { ...env, SOCIAL })
    response.headers.set('X-Local-D1', JSON.stringify(totals))
    return response
  },
}
