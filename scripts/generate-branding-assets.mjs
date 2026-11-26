import { copyFileSync, mkdirSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const destDir = process.argv[2] ? resolve(process.argv[2]) : join(root, 'android', 'app', 'src', 'main', 'assets', 'branding')

mkdirSync(destDir, { recursive: true })
copyFileSync(join(root, 'shared', 'branding', 'logos.json'), join(destDir, 'logos.json'))
copyFileSync(join(root, 'shared', 'fonts', 'catalog.json'), join(destDir, 'fonts.json'))
console.log(`Synced branding assets -> ${destDir}`)
