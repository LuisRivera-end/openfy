import { build } from 'esbuild'
import { copyFile, mkdir, readFile, stat, writeFile } from 'node:fs/promises'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const __filename = fileURLToPath(import.meta.url)
const __dirname = path.dirname(__filename)
const repoRoot = path.resolve(__dirname, '..')

const outArg = process.argv[2] || path.join('output', 'recap-player')
const outDir = path.resolve(repoRoot, outArg)
const fontsOutDir = path.join(outDir, 'fonts')

const fontCopies = [
  { src: path.join(repoRoot, 'node_modules', '@fontsource', 'anton', 'files', 'anton-latin-400-normal.woff2'), dest: 'anton.woff2' },
  { src: path.join(repoRoot, 'shared', 'fonts', 'rubik', 'Rubik[wght].ttf'), dest: 'Rubik[wght].ttf' },
  { src: path.join(repoRoot, 'android', 'app', 'src', 'main', 'res', 'font', 'inter_regular.ttf'), dest: 'inter_regular.ttf' },
  { src: path.join(repoRoot, 'android', 'app', 'src', 'main', 'res', 'font', 'inter_medium.ttf'), dest: 'inter_medium.ttf' },
  { src: path.join(repoRoot, 'android', 'app', 'src', 'main', 'res', 'font', 'inter_semibold.ttf'), dest: 'inter_semibold.ttf' },
  { src: path.join(repoRoot, 'android', 'app', 'src', 'main', 'res', 'font', 'inter_bold.ttf'), dest: 'inter_bold.ttf' },
  { src: path.join(repoRoot, 'public', 'fonts', 'nunito-900-latin.woff2'), dest: 'nunito-900-latin.woff2' },
  { src: path.join(repoRoot, 'public', 'fonts', 'nunito-900-latin-ext.woff2'), dest: 'nunito-900-latin-ext.woff2' },
]

const allowedExternalOrigins = new Set([
  'http://www.w3.org/2000/svg',
  'http://www.w3.org/1999/xhtml', // W3C DOM namespace constant emitted by GSAP's createElementNS helper
  'https://recap.openfy.local',
  'https://gsap.com', // Static string inside GSAP's null-target console warning (never fetched)
])

const urlRegex = /https?:\/\/[^\s"'`)<>]+/gi

function findForbiddenUrls(content, fileLabel) {
  const hits = []
  let match
  urlRegex.lastIndex = 0
  while ((match = urlRegex.exec(content)) !== null) {
    const raw = match[0].replace(/[;,.)\]}]+$/, '')
    const isAllowed = [...allowedExternalOrigins].some(
      prefix => raw === prefix || raw.startsWith(prefix + '/'),
    )
    if (!isAllowed) {
      hits.push(`${fileLabel}: ${raw}`)
    }
  }
  return hits
}

async function buildNotice() {
  const [gsapPkgRaw, rubikOfl, nunitoOfl] = await Promise.all([
    readFile(path.join(repoRoot, 'node_modules', 'gsap', 'package.json'), 'utf8'),
    readFile(path.join(repoRoot, 'shared', 'fonts', 'rubik', 'OFL.txt'), 'utf8'),
    readFile(path.join(repoRoot, 'public', 'fonts', 'Nunito-OFL.txt'), 'utf8'),
  ])
  const gsapPkg = JSON.parse(gsapPkgRaw)
  return [
    'Openfy Recap Player - Third-Party Notices',
    '==========================================',
    '',
    `1. GSAP ${gsapPkg.version}`,
    `License: ${gsapPkg.license || "Standard 'no charge' license"}`,
    'Copyright (c) GreenSock / Webflow.',
    '',
    '2. Rubik Variable Font (Rubik[wght].ttf)',
    '----------------------------------------',
    rubikOfl.trim(),
    '',
    '3. Inter Font Family (inter_regular.ttf, inter_medium.ttf, inter_semibold.ttf, inter_bold.ttf)',
    '----------------------------------------------------------------------------------------------',
    'Copyright 2020 The Inter Project Authors (https://github.com/rsms/inter)',
    'Licensed under the SIL Open Font License, Version 1.1 (same license terms as below).',
    'Available at: https://scripts.sil.org/OFL',
    '',
    '4. Nunito Font (nunito-900-latin.woff2, nunito-900-latin-ext.woff2)',
    '-------------------------------------------------------------------',
    nunitoOfl.trim(),
    ...await Promise.all(['@fontsource/anton/LICENSE', 'gifenc/LICENSE.md', 'mp4-muxer/LICENSE'].map(async file =>
      file + '\n' + await readFile(path.join(repoRoot, 'node_modules', file), 'utf8'))),
    '',
  ].join('\n')
}

async function main() {
  await mkdir(fontsOutDir, { recursive: true })

  await build({
    entryPoints: [path.join(repoRoot, 'recap-player', 'src', 'standalone.ts')],
    bundle: true,
    format: 'iife',
    platform: 'browser',
    target: 'es2022',
    minify: true,
    legalComments: 'none',
    loader: { '.json': 'json' },
    outfile: path.join(outDir, 'recap-player.js'),
    external: ['./fonts/*'],
    logLevel: 'silent',
    plugins: [
      {
        name: 'external-local-fonts',
        setup(buildApi) {
          buildApi.onResolve({ filter: /^\.\/fonts\// }, args => ({
            path: args.path,
            external: true,
          }))
        },
      },
    ],
  })

  for (const font of fontCopies) {
    await copyFile(font.src, path.join(fontsOutDir, font.dest))
  }

  await copyFile(
    path.join(repoRoot, 'recap-player', 'index.html'),
    path.join(outDir, 'index.html'),
  )

  const notice = await buildNotice()
  await writeFile(path.join(outDir, 'NOTICE-recap.txt'), notice, 'utf8')

  const generatedFiles = [
    path.join(outDir, 'index.html'),
    path.join(outDir, 'recap-player.js'),
    path.join(outDir, 'recap-player.css'),
  ]

  const forbidden = []
  for (const filePath of generatedFiles) {
    const info = await stat(filePath)
    if (info.size <= 0) {
      throw new Error(`Generated file is empty: ${filePath}`)
    }
    const text = await readFile(filePath, 'utf8')
    forbidden.push(...findForbiddenUrls(text, path.basename(filePath)))
  }

  const noticeInfo = await stat(path.join(outDir, 'NOTICE-recap.txt'))
  if (noticeInfo.size <= 0) {
    throw new Error('Generated NOTICE-recap.txt is empty')
  }

  for (const font of fontCopies) {
    const fontInfo = await stat(path.join(fontsOutDir, font.dest))
    if (fontInfo.size <= 0) {
      throw new Error(`Copied font is empty: ${font.dest}`)
    }
  }

  if (forbidden.length > 0) {
    throw new Error(`External URLs detected in generated bundle:\n${forbidden.join('\n')}`)
  }

  const summary = await Promise.all([
    ...generatedFiles.map(async p => `${path.basename(p)} (${(await stat(p)).size} B)`),
    `NOTICE-recap.txt (${noticeInfo.size} B)`,
    `fonts/ (${fontCopies.length} files)`,
  ])
  console.log(`Built recap-player bundle at ${outDir}: ${summary.join(', ')}`)
}

main().catch((err) => {
  console.error(err)
  process.exit(1)
})
