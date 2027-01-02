import { spawnSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, describe, expect, it } from 'vitest'

const MB = 1024 * 1024
const folders: string[] = []
afterEach(() => { for (const folder of folders.splice(0)) rmSync(folder, { recursive: true, force: true }) })

type Curve = [warm: number, mid: number, end: number, extra: number]

function session(folder: string, group: string, curve: Curve, notes: string[] = [], web: Curve = [0, 0, 0, 0]) {
  mkdirSync(folder, { recursive: true })
  for (const [index, name] of ['warm', 'mid', 'end', 'extra'].entries()) {
    writeFileSync(join(folder, `checkpoint-${name}`), JSON.stringify({
      name, memory: { at: index + 1, appBytes: curve[index]! * MB, webKitBytes: web[index]! * MB, webKitProcesses: 1 }
    }))
  }
  writeFileSync(join(folder, 'done.json'), JSON.stringify({ group, iterations: 50, audioErrors: 0, aliveWindows: {}, notes }))
}

function judge(app: Curve, twin?: Curve | 'missing', notes: string[] = [], web?: Curve, twinWeb?: Curve) {
  const folder = mkdtempSync(join(tmpdir(), 'openfy-memoria-'))
  folders.push(folder)
  session(folder, 'paginas', app, [], web)
  if (Array.isArray(twin)) session(join(folder, 'gemelo'), 'gemelo-paginas', twin, notes, twinWeb)
  const run = spawnSync(process.execPath, ['macos/scripts/memoria.mjs', folder], {
    encoding: 'utf8', env: { ...process.env, LEAKS: '0', GEMELO: twin ? '1' : '', GITHUB_STEP_SUMMARY: '' }
  })
  const report = JSON.parse(readFileSync(join(folder, 'memoria.json'), 'utf8')) as { failures: string[], controlBytes: number }
  expect(run.status).toBe(report.failures.length ? 1 : 0)
  return report
}

describe('memory rule of the Mac stability groups', () => {
  it('fails on a growth that continues when there is no control window', () => {
    expect(judge([163.9, 165.7, 168.2, 169.4]).failures).toHaveLength(1)
  })

  it('discounts what the same system controls keep by themselves', () => {
    const report = judge([163.9, 165.7, 168.2, 169.4], [60, 61, 62, 63.2])
    expect(report.failures).toEqual([])
    expect(report.controlBytes).toBeCloseTo(MB, -1)
  })

  it('fails on what the app grows beyond the control', () => {
    expect(judge([160, 162, 167, 172], [60, 61, 62, 63]).failures).toHaveLength(2)
    expect(judge([165, 166, 169, 172], [60, 60.5, 61, 61.5]).failures).toHaveLength(1)
  })

  it('ignores a single jump of the control', () => {
    const report = judge([163.9, 165.7, 168.2, 169.4], [60, 61, 66, 66])
    expect(report.controlBytes).toBe(0)
    expect(report.failures).toHaveLength(1)
  })

  it('also discounts the control from the 5 % limit', () => {
    expect(judge([100, 102, 104, 106], [60, 62, 64, 66]).failures).toEqual([])
    expect(judge([100, 104, 108, 112], [60, 61, 62, 63]).failures).toContainEqual(expect.stringContaining('5 %'))
  })

  it('discounts the page processes only from the page processes', () => {
    const web: Curve = [8, 10, 12.5, 15]
    expect(judge([160, 160, 160, 160], [60, 60, 60, 60], [], web, web).failures).toEqual([])
    expect(judge([160, 162.5, 165, 167.5], [60, 60, 60, 60], [], [8, 8, 8, 8], web).failures).toHaveLength(1)
  })

  it('warns about a single jump of up to 3 MB that then stays flat', () => {
    // 2.4 MB over 115 MB is more than 2 %, but nothing grows afterwards.
    expect(judge([114, 115, 117.4, 117.5]).failures).toEqual([])
    expect(judge([160, 160, 163, 163]).failures).toEqual([])
  })

  it('fails on a single jump of more than 3 MB', () => {
    expect(judge([160, 160, 163.1, 163.1]).failures).toEqual([expect.stringContaining('más de 3 MB')])
  })

  it('fails when the memory keeps growing after the jump', () => {
    expect(judge([114, 115, 117.4, 118.2]).failures).toEqual([expect.stringContaining('sigue subiendo')])
    expect(judge([160.8, 160.8, 163.5, 167.3]).failures).toEqual([expect.stringContaining('sigue subiendo')])
  })

  it('fails when the control did not finish', () => {
    expect(judge([165, 165, 165, 165], 'missing').failures).toHaveLength(1)
    expect(judge([165, 165, 165, 165], [60, 60, 60, 60], ['the twin found no controls']).failures).toHaveLength(1)
  })
})
