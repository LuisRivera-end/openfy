import { copyFileSync, mkdirSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const srcDir = join(root, 'shared', 'locales')
const destDir = process.argv[2] ? resolve(process.argv[2]) : join(root, 'android', 'app', 'src', 'main', 'assets', 'locales')

mkdirSync(destDir, { recursive: true })
for (const file of ['es-MX.json', 'en-US.json']) {
  copyFileSync(join(srcDir, file), join(destDir, file))
}
console.log(`Synced shared/locales -> ${destDir}`)
