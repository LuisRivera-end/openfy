import { eq, desc } from 'drizzle-orm'
import { statSync } from 'node:fs'
import { rm } from 'node:fs/promises'
import { basename, join } from 'node:path'
import { getDatabase, dataPaths } from '../database'
import { assets, imports, playlists, tracks, youtubeSongs, youtubeAudio } from '../database/schema'
import type { Asset, ImportJob, Library, Track, StoredYouTubeAudio } from '../../shared/types/music'
import { capturePlaylist } from './device-sync'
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
  audibleEndMs?: number | null
  introBpm?: number | null
  introDownbeatMs?: number | null
  introGridConfidence?: number | null
  outroBpm?: number | null
  outroDownbeatMs?: number | null
  outroGridConfidence?: number | null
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
      ...(row.audibleEndMs != null ? { audibleEndMs: row.audibleEndMs } : {}),
      ...(row.introBpm != null ? { introBpm: row.introBpm } : {}),
      ...(row.introDownbeatMs != null ? { introDownbeatMs: row.introDownbeatMs } : {}),
      ...(row.introGridConfidence != null ? { introGridConfidence: row.introGridConfidence } : {}),
      ...(row.outroBpm != null ? { outroBpm: row.outroBpm } : {}),
      ...(row.outroDownbeatMs != null ? { outroDownbeatMs: row.outroDownbeatMs } : {}),
      ...(row.outroGridConfidence != null ? { outroGridConfidence: row.outroGridConfidence } : {}),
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

export async function deleteLocalTrack(id: string): Promise<boolean> {
  if (!id || /^youtube:/.test(id)) return false
  const db = getDatabase()
  const row = db.select().from(tracks).where(eq(tracks.id, id)).get()
  if (!row) return false
  const paths = dataPaths()
  const filesToDelete: string[] = []
  const changedPlaylists: string[] = []

  db.transaction(tx => {
    tx.delete(tracks).where(eq(tracks.id, id)).run()
    tx.update(imports).set({ trackId: null }).where(eq(imports.trackId, id)).run()

    const now = Date.now()
    for (const playlist of tx.select().from(playlists).all()) {
      if (!playlist.trackIds.includes(id)) continue
      const nextIds = playlist.trackIds.filter(trackId => trackId !== id)
      tx.update(playlists)
        .set({ trackIds: nextIds, revision: playlist.revision + 1, updatedAt: now })
        .where(eq(playlists.id, playlist.id))
        .run()
      changedPlaylists.push(playlist.id)
    }

    const remainingTracks = tx.select().from(tracks).all()
    const remainingAudio = tx.select().from(youtubeAudio).all()
    const referencedAssets = new Set<string>()
    for (const item of remainingTracks) {
      referencedAssets.add(item.originalId)
      if (item.mobileId) referencedAssets.add(item.mobileId)
    }
    for (const item of remainingAudio) referencedAssets.add(item.assetId)

    const candidateAssetIds = [...new Set([row.originalId, row.mobileId].filter((value): value is string => !!value))]
    for (const assetId of candidateAssetIds) {
      if (referencedAssets.has(assetId)) continue
      const asset = tx.select().from(assets).where(eq(assets.id, assetId)).get()
      if (!asset) continue
      tx.delete(assets).where(eq(assets.id, assetId)).run()
      const dir = asset.variant === 'mobile' ? paths.mobile : paths.originals
      filesToDelete.push(join(dir, basename(asset.filename)))
    }

    const artwork = row.metadata.artwork
    if (artwork && artwork.startsWith('/api/artwork/')) {
      const stillReferenced = remainingTracks.some(item => item.metadata.artwork === artwork)
        || remainingAudio.some(item => item.artwork === artwork)
      if (!stillReferenced) {
        filesToDelete.push(join(paths.artwork, basename(artwork)))
      }
    }
  })

  for (const playlistId of changedPlaylists) capturePlaylist(playlistId)
  await Promise.all(filesToDelete.map(file => rm(file, { force: true }).catch(() => {})))
  return true
}
