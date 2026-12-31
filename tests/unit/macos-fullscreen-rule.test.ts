import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, describe, expect, it } from 'vitest'
import { cutWindows, longBlocks } from '../../macos/scripts/informe.mjs'

const folders: string[] = []
afterEach(() => { for (const folder of folders.splice(0)) rmSync(folder, { recursive: true, force: true }) })

const screen = [1600, 1200]
const cut = [1284, 844]
type Sample = { at: number, entry: number, full?: boolean, window?: number[], server: number[] }

function judge(samples: Sample[]) {
  const folder = mkdtempSync(join(tmpdir(), 'openfy-pantalla-'))
  folders.push(folder)
  writeFileSync(join(folder, 'fullscreen.jsonl'), samples
    .map(sample => JSON.stringify({ title: 'Big Picture', full: true, screen, window: screen, repairs: 0, ...sample })).join('\n'))
  return cutWindows(folder)
}

describe('long block rule of the Mac recordings', () => {
  it('fails only when the app stops answering for five seconds', () => {
    const folder = mkdtempSync(join(tmpdir(), 'openfy-pantalla-'))
    folders.push(folder)
    writeFileSync(join(folder, 'hangs.jsonl'), [
      { level: 'block', ms: 3_450, screen: 'settings' },
      { level: 'stuck', ms: 5_000, screen: 'bigPicture' },
      { level: 'block', ms: 7_226, screen: 'bigPicture', turns: 40 }
    ].map(hang => JSON.stringify(hang)).join('\n'))
    expect(longBlocks(folder)).toEqual([expect.stringContaining('7.2 s en bigPicture')])
  })
})

describe('full screen rule of the Mac recordings', () => {
  it('passes when the window server draws the whole screen', () => {
    expect(judge([{ at: 0, entry: 0, server: screen }, { at: 1_000, entry: 0, server: screen }])).toEqual([])
  })
  it('fails when the window stays cut', () => {
    expect(judge([{ at: 0, entry: 0, server: cut }, { at: 1_000, entry: 0, server: cut }])).toHaveLength(1)
  })
  it('passes when the app corrects it', () => {
    expect(judge([{ at: 0, entry: 0, server: cut }, { at: 1_000, entry: 0, server: screen }])).toEqual([])
  })
  it('does not mix two launches that share the entry number', () => {
    expect(judge([{ at: 0, entry: 0, server: cut }, { at: 30_000, entry: 0, server: screen }])).toHaveLength(1)
  })
  it('compares a window that left full screen only with its own size', () => {
    expect(judge([{ at: 0, entry: 1, full: false, window: [1180, 760], server: [1180, 760] }])).toEqual([])
    expect(judge([{ at: 0, entry: 1, full: false, window: [1180, 760], server: screen }])).toHaveLength(1)
  })
  it('passes without data', () => {
    const folder = mkdtempSync(join(tmpdir(), 'openfy-pantalla-'))
    folders.push(folder)
    expect(cutWindows(folder)).toEqual([])
  })
})
