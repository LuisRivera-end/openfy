import { arch, cpus, release, totalmem, type } from 'node:os'
import { recentFailures } from './session-diagnostics'
import { redactReport } from '../../shared/utils/contact-report'

/** Absolute paths never leave the server over HTTP. */
export const withoutPaths = (text: string) => text
  .replace(/\b[A-Z]:[\\/](?!\/)[^"'\r\n]*?(?=\\?["'\r\n]|$)/gi, '<path>')
  .replace(/(?<![\w:/.-])\/(?:home|Users|root|mnt|media|srv|var|opt|tmp|usr|etc|run|data)\/[^\s"']*/g, '<path>')

export const contactDiagnostics = () => ({
  system: `${type()} ${release()} ${arch()} · Node ${process.versions.node} · ${cpus()[0]?.model.trim() || '?'} · ${Math.round(totalmem() / 1024 ** 3)} GB`,
  log: redactReport(withoutPaths(recentFailures())),
})
