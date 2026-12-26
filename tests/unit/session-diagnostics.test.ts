import { expect, it } from 'vitest'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { diagnosticError, diagnosticTarget, recentFailures, sessionDiagnostic } from '../../server/utils/session-diagnostics'
import { withoutPaths } from '../../server/utils/contact-diagnostics'

it('keeps only recent failures in memory when there is no log directory', () => {
  const previous = process.env.OPENFY_SESSION_LOG_DIR
  delete process.env.OPENFY_SESSION_LOG_DIR
  try {
    sessionDiagnostic('http.outgoing', 'completed', { target: 'ignored' })
    for (let index = 0; index < 120; index++) sessionDiagnostic('http.outgoing', 'failed', { target: `call-${index}` })
    const lines = recentFailures().split('\n')
    expect(lines).toHaveLength(100)
    expect(JSON.parse(lines.at(-1)!)).toMatchObject({ outcome: 'failed', target: 'call-119' })
    expect(recentFailures()).not.toContain('ignored')
  } finally { if (previous !== undefined) process.env.OPENFY_SESSION_LOG_DIR = previous }
})

it('removes absolute paths before a log leaves over HTTP', () => {
  expect(withoutPaths('open "C:\\\\Users\\\\ana\\\\a b.mp3" and \'/home/ana/a.mp3\' /api/tracks https://a.com/home/x'))
    .toBe('open "<path>" and \'<path>\' /api/tracks https://a.com/home/x')
})

it('records request evidence without signed queries or credentials and tolerates unavailable logging', async () => {
  const directory = await mkdtemp(join(tmpdir(), 'openfy-session-'))
  const previous = process.env.OPENFY_SESSION_LOG_DIR
  try {
    process.env.OPENFY_SESSION_LOG_DIR = directory
    sessionDiagnostic('http.outgoing', 'failed', { target: diagnosticTarget('https://user:password@example.com/image?token=secret'), status: 503, elapsedMs: 25, error: 'Failed https://example.com/image?token=secret' })
    const log = await readFile(join(directory, 'backend.jsonl'), 'utf8')
    expect(log).not.toContain('secret'); expect(log).not.toContain('password')
    expect(JSON.parse(log)).toMatchObject({ operation: 'http.outgoing', status: 503, elapsedMs: 25, target: 'https://example.com/image' })
    expect(diagnosticError({ name: 'Error', message: 'Invalid request', statusCode: 400 })).toMatchObject({ status: 400, error: 'Invalid request' })
    process.env.OPENFY_SESSION_LOG_DIR = join(directory, 'missing')
    expect(() => sessionDiagnostic('test', 'failed')).not.toThrow()
  } finally {
    if (previous === undefined) delete process.env.OPENFY_SESSION_LOG_DIR
    else process.env.OPENFY_SESSION_LOG_DIR = previous
    await rm(directory, { recursive: true, force: true })
  }
})
