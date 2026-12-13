import { eq, desc } from 'drizzle-orm'
import { statSync } from 'node:fs'
import { join } from 'node:path'
import { getDatabase, dataPaths } from '../database'
import { assets, imports, playlists, tracks, youtubeSongs, youtubeAudio } from '../database/schema'
import type { Asset, ImportJob, Library, Track, StoredYouTubeAudio } from '../../shared/types/music'
import { readStoredAudioAsync } from './stored-audio'

/** Only a successful measurement (scanned = 1) is exposed; unmeasurable tracks stay without `loudness`. */
export function trackLoudness(row: { loudnessLufs: number | null; truePeakDb: number | null; loudnessScanned: number }): Pick<Track, 'loudness'> {
  return row.loudnessScanned === 1 && row.loudnessLufs !== null ? { loudness: { integrated: row.loudnessLufs, truePeak: row.truePeakDb } } : {}
}

/** Exposes mix analysis when scanned (1) or queued for background re-scan (0) with valid core metrics; unmeasurable/empty rows stay without `mixAnalysis`. */
export function trackMixAnalysis(row: {
  bpm: number | null
  beatOffsetMs: number | null
  camelot: string | null
  bpmConfidence?: number | null
  keyConfidence?: number | null
  introEndMs: number | null
  introPeakMs: number | null
  outroFadeStartMs: number | null
  outroStartMs: number | null
  mixAnalyzedAt: number | null
  mixScanned: number
}): Pick<Track, 'mixAnalysis'> {
  if (
    (row.mixScanned !== 1 && row.mixScanned !== 0)
    || row.bpm === null
    || row.beatOffsetMs === null
    || row.camelot === null
    || row.mixAnalyzedAt === null
  ) return {}
  return {
    mixAnalysis: {
      bpm: row.bpm,
      beatOffsetMs: row.beatOffsetMs,
      camelot: row.camelot,
      ...(row.bpmConfidence != null ? { bpmConfidence: row.bpmConfidence } : {}),
      ...(row.keyConfidence != null ? { keyConfidence: row.keyConfidence } : {}),
      ...(row.introEndMs != null ? { introEndMs: row.introEndMs } : {}),
      ...(row.introPeakMs != null ? { introPeakMs: row.introPeakMs } : {}),
      ...(row.outroFadeStartMs != null ? { outroFadeStartMs: row.outroFadeStartMs } : {}),
      ...(row.outroStartMs != null ? { outroStartMs: row.outroStartMs } : {}),
      analyzedAt: row.mixAnalyzedAt,
    },
  }
}

export async function readLibraryAsync(): Promise<Library> { return readLibrary(await readStoredAudioAsync()) }

export function readLibrary(verifiedAudio?: Map<string, StoredYouTubeAudio> | 'on-demand'): Library {
  const db = getDatabase()
  const rows = db.select().from(assets).all()
  const assetMap = new Map(rows.map(({ filename: _filename, ...asset }) => [asset.id, asset]))
  const onDemand = verifiedAudio === 'on-demand'
  const audioRows = !verifiedAudio || onDemand ? new Map(db.select().from(youtubeAudio).all().map(audio => [audio.videoId, audio])) : undefined
  const filenames = audioRows?.size ? new Map(rows.map(asset => [asset.id, asset.filename])) : undefined
  // Reuse checks within this snapshot so the next read sees downloads changed on disk.
  const available = new Map<string, boolean>()
  let originals: string | undefined
  const getAudio = (videoId: string): StoredYouTubeAudio | undefined => {
    if (verifiedAudio && verifiedAudio !== 'on-demand') return verifiedAudio.get(videoId)
    const audio = audioRows?.get(videoId)
    if (!audio) return
    const asset = assetMap.get(audio.assetId)
    if (!asset) return
    if (!available.has(asset.id)) {
      try { available.set(asset.id, statSync(join(originals ??= dataPaths().originals, filenames!.get(asset.id)!)).size === asset.bytes) }
      catch { available.set(asset.id, false) }
    }
    if (available.get(asset.id)) return { asset, duration: audio.duration, artwork: audio.artwork, palette: audio.palette, downloadedAt: audio.downloadedAt }
  }
  return {
    tracks: db.select().from(tracks).all().map(row => ({
      ...row.metadata,
      original: assetMap.get(row.originalId) as Asset,
      mobile: row.mobileId ? assetMap.get(row.mobileId) || null : null,
      favorite: row.favorite,
      conversion: row.conversion,
      conversionError: row.conversionError,
      conversionProgress: row.conversionProgress,
      ...trackLoudness(row),
      ...trackMixAnalysis(row),
    })).sort((a, b) => b.addedAt - a.addedAt),
    playlists: db.select().from(playlists).orderBy(desc(playlists.updatedAt)).all(),
    youtubeSongs: db.select({ song: youtubeSongs.song, favorite: youtubeSongs.favorite, addedAt: youtubeSongs.addedAt })
      .from(youtubeSongs).orderBy(desc(youtubeSongs.addedAt)).all().map(saved => {
        const { videoId } = saved.song
        if (onDemand) {
          if (!audioRows?.has(videoId)) return saved
          let localAudio: StoredYouTubeAudio | undefined
          return { ...saved, get localAudio() { return localAudio ??= getAudio(videoId) } }
        }
        const localAudio = getAudio(videoId)
        return localAudio ? { ...saved, localAudio } : saved
      }),
  }
}

export function readImports(): ImportJob[] {
  return getDatabase().select().from(imports).orderBy(desc(imports.createdAt)).limit(100).all()
    .map(({ stagingPath: _path, ...job }) => job)
}

export function findTrack(id: string) {
  return getDatabase().select().from(tracks).where(eq(tracks.id, id)).get()
}

export function readTracks(ids: string[]): Track[] {
  const db = getDatabase()
  return ids.flatMap(id => {
    const row = db.select().from(tracks).where(eq(tracks.id, id)).get()
    if (!row) return []
    const original = db.select().from(assets).where(eq(assets.id, row.originalId)).get()
    const mobile = row.mobileId ? db.select().from(assets).where(eq(assets.id, row.mobileId)).get() : null
    if (!original) return []
    const { filename: _originalPath, ...originalAsset } = original
    const mobileAsset = mobile ? (({ filename: _filename, ...asset }) => asset)(mobile) : null
    return [{ ...row.metadata, original: originalAsset, mobile: mobileAsset, favorite: row.favorite,
      conversion: row.conversion, conversionError: row.conversionError, conversionProgress: row.conversionProgress, ...trackLoudness(row), ...trackMixAnalysis(row) }]
  })
}
