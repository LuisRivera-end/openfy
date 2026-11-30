import sharp from 'sharp'
import { mkdir, readFile, writeFile } from 'node:fs/promises'
import { join } from 'node:path'

const root = new URL('..', import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1')
const webIcons = join(root, 'public', 'icons')
const windowsIcons = join(root, 'desktop', 'Openfy.Windows', 'Assets')
const androidDrawables = join(root, 'android', 'app', 'src', 'main', 'res', 'drawable')
const manifestPath = join(root, 'android', 'app', 'src', 'main', 'AndroidManifest.xml')

const checkMode = process.argv.includes('--check')

const catalog = JSON.parse(await readFile(join(root, 'shared', 'branding', 'logos.json'), 'utf8'))
const baseSvg = (await readFile(join(webIcons, 'openfy.svg'), 'utf8')).replace(/\r\n/g, '\n')
const baseAndroidXml = (await readFile(join(androidDrawables, 'ic_openfy.xml'), 'utf8')).replace(/\r\n/g, '\n')

function recolorSvg(svg, bg, accent) {
  return svg
    .replace(/#09090b/gi, bg.toLowerCase())
    .replace(/#1ed760/gi, accent.toLowerCase())
}

function pngFromSvg(svg, size, square = false) {
  const source = square ? svg.replace(' rx="112"', '') : svg
  // Render the vector at the target resolution, including sizes above 512px.
  return sharp(Buffer.from(source), { density: 72 * size / 512 })
    .resize(size, size).png().toBuffer()
}

async function icoFromSvg(svg) {
  // Include exact sizes for Windows shell surfaces and common display scales.
  const sizes = [16, 20, 24, 30, 32, 36, 40, 48, 60, 64, 72, 80, 96, 128, 256]
  const directory = Buffer.alloc(6 + sizes.length * 16)
  directory.writeUInt16LE(1, 2)
  directory.writeUInt16LE(sizes.length, 4)
  const images = []
  let offset = directory.length
  for (const [index, size] of sizes.entries()) {
    const image = await pngFromSvg(svg, size)
    const entry = 6 + index * 16
    directory.writeUInt8(size === 256 ? 0 : size, entry)
    directory.writeUInt8(size === 256 ? 0 : size, entry + 1)
    directory.writeUInt16LE(1, entry + 4)
    directory.writeUInt16LE(32, entry + 6)
    directory.writeUInt32LE(image.length, entry + 8)
    directory.writeUInt32LE(offset, entry + 12)
    images.push(image)
    offset += image.length
  }
  return Buffer.concat([directory, ...images])
}

const stale = []

async function syncFile(filePath, content) {
  const expected = Buffer.isBuffer(content) ? content : Buffer.from(content, 'utf8')
  if (checkMode) {
    try {
      const actual = await readFile(filePath)
      if (!actual.equals(expected)) stale.push(filePath)
    } catch {
      stale.push(filePath)
    }
    return
  }
  await mkdir(join(filePath, '..'), { recursive: true })
  await writeFile(filePath, expected)
}

for (const logo of catalog.logos) {
  const isClassic = logo.id === 'classic'
  const svg = isClassic ? baseSvg : recolorSvg(baseSvg, logo.bg, logo.accent)
  const webDir = isClassic ? webIcons : join(webIcons, logo.id)

  if (!isClassic) {
    await syncFile(join(webDir, 'openfy.svg'), svg)
    const androidXml = recolorSvg(baseAndroidXml, logo.bg, logo.accent)
    await syncFile(join(androidDrawables, `${logo.androidDrawable}.xml`), androidXml)
  }

  for (const size of [192, 512, 1024]) {
    await syncFile(join(webDir, `icon-${size}.png`), await pngFromSvg(svg, size))
  }
  await syncFile(join(webDir, 'maskable-512.png'), await pngFromSvg(svg, 512, true))
  await syncFile(join(webDir, 'apple-touch-icon.png'), await pngFromSvg(svg, 1024, true))
  for (const size of [120, 152, 167, 180]) {
    await syncFile(join(webDir, `apple-touch-icon-${size}.png`), await pngFromSvg(svg, size, true))
  }

  await syncFile(join(windowsIcons, `${logo.windowsPrefix}.png`), await pngFromSvg(svg, 1024))
  await syncFile(join(windowsIcons, `${logo.windowsPrefix}.ico`), await icoFromSvg(svg))

  if (logo.lightBg && logo.lightAccent) {
    const lightSvg = recolorSvg(baseSvg, logo.lightBg, logo.lightAccent)
    if (!isClassic) {
      await syncFile(join(webIcons, `${logo.id}-light`, 'openfy.svg'), lightSvg)
    }
    await syncFile(join(windowsIcons, `${logo.windowsPrefix}-light.png`), await pngFromSvg(lightSvg, 1024))
  }
}

if (checkMode) {
  const manifest = await readFile(manifestPath, 'utf8')
  for (const logo of catalog.logos) {
    if (!manifest.includes(`android:name="${logo.androidAlias}"`)) {
      stale.push(`${manifestPath} (missing <activity-alias> ${logo.androidAlias})`)
    }
  }
  if (stale.length) {
    console.error(`Out of date icons/aliases:\n${stale.join('\n')}\nRun npm run icons.`)
    process.exit(1)
  }
}
