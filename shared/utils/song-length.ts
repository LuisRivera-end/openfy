/** Seconds of difference allowed when one length is compared with twice the other: catalogs round to whole seconds. */
export const DOUBLED_LENGTH_TOLERANCE_SEC = 3

/**
 * Apple's media stack can report about twice the real length of YouTube's fragmented MP4.
 * The same recording never doubles its length, so a length that is twice a known one is that mistake.
 */
export function isDoubledLength(seconds: number | null | undefined, known: number | null | undefined): boolean {
  if (!Number.isFinite(seconds) || !Number.isFinite(known) || known! <= DOUBLED_LENGTH_TOLERANCE_SEC * 2) return false
  return Math.abs(seconds! - known! * 2) <= DOUBLED_LENGTH_TOLERANCE_SEC
}

/** The measured length, or the known one when the measurement is doubled. */
export function realLength(measured: number, known: number | null | undefined): number {
  return isDoubledLength(measured, known) ? known! : measured
}
