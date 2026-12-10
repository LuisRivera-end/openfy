import { writeFileSync } from 'node:fs'
// Regenerates tests/fixtures/kinetic-lyrics-contract.json from shared/utils/kinetic.ts (review the diff: the fixture pins the C# and Kotlin twins).
const k = await import('../shared/utils/kinetic.ts')
const songs = {
  interpolated: [
    { time: 10, text: 'I never knew somebody like you' },
    { time: 13, text: 'Falling just as hard' },
    { time: 15.5, text: '' },
    { time: 22, text: 'to the stars' },
  ],
  realWords: [
    { time: 5, text: 'close to the', words: [{ time: 5, text: 'close ' }, { time: 5.6, text: 'to ', end: 5.9 }, { time: 6.2, text: 'the' }], end: 7 },
    { time: 7.2, text: 'stars too', words: [{ time: 7.2, text: 'stars ' }, { time: 8, text: 'too', end: 9.5 }] },
  ],
  lastLine: [{ time: 3, text: 'Ño ñandú' }],
  manyLines: Array.from({ length: 11 }, (_, i) => ({ time: i * 2, text: `line ${i} word` })),
  clamped: [{ time: 0, text: 'a b' }, { time: 30, text: 'c' }],
  semanticIcons: [
    { time: 1, text: "«Stars!» Star's ¡Corazón! Relámpago," },
    { time: 4, text: 'love love fire moon' },
    { time: 7, text: 'SPARKLE SUN cloud SNOW wave leaf flower' },
    { time: 10, text: 'butterfly planet globe wing eye lips ghost' },
    { time: 13, text: 'skull crown diamond infinity hourglass key lock' },
    { time: 16, text: 'music vinyl mic wine home heartbreak' },
  ],
}
const trackId = 'youtube:dQw4w9WgXcQ'
const out = {
  constants: k.BIG_PICTURE_SCENES,
  styles: ['classic', 'scenes', 'Scenes', null, 3, 'word'].map(input => ({ input, expected: k.bigPictureStyle(input) })),
  hashes: ['', 'a', trackId, 'local:42', 'ñandú'].map(input => ({ input, expected: k.fnv1a(input) })),
  interpolation: Object.entries(songs).flatMap(([song, lines]) => lines.map((line, i) => {
    const nextTime = lines.slice(i + 1).find(c => c.time > line.time)?.time ?? null
    return { song, line, nextTime, expected: k.interpolateWords(line, nextTime) }
  })),
  songs: Object.entries(songs).map(([name, lines]) => {
    const words = k.kineticWords(structuredClone(lines), trackId)
    const sections = k.sceneSections(words, trackId)
    const times = [...new Set([-1, 0, ...words.flatMap(w => [w.time, w.end + .01, w.end + 1.6, w.time - .9]), 999].map(t => Math.round(t * 1000) / 1000))].sort((a, b) => a - b)
    const pick = (w) => w && { line: w.line, word: w.word }
    return { name, trackId, lines, words, sections,
      stacks: times.map(t => { const s = k.kineticStack(words, t); return { position: Math.round(t * 1000) / 1000, prev: pick(s.prev), current: pick(s.current), next: pick(s.next), progress: Math.round(s.progress * 1000) / 1000 } }),
      scenes: times.map(t => ({ position: Math.round(t * 1000) / 1000, section: k.sceneAt(sections, t).index })) }
  }),
  emptySong: { trackId: 'local:7', sections: k.sceneSections([], 'local:7') },
}
let text = JSON.stringify(out, null, 2)
for (let i = 0; i < 3; i++) text = text.replace(/([{[])\n\s+([^{}\[\]]*?)\n\s+([}\]])/g, (_m, open, body, close) => open + body.replace(/\n\s+/g, ' ') + close)
writeFileSync(new URL('../tests/fixtures/kinetic-lyrics-contract.json', import.meta.url), text + '\n')
