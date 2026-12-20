import type { RecapSummary } from '../../../shared/types/recap'
import { buildStorySlides, type RecapSlideKind } from '../core/format'

const order: RecapSlideKind[] = ['intro','minutes','topTrack','topTracks','topArtist','topArtists','topAlbum','topAlbums','topGenres','hour','weekday','streak','discoveries','summary']
const seconds = [5,5,6.5,10.9,5,7.55,6.55,10.55,7.55,5.1,8.6,7.95,8.5,10]
const cuts = [350,540,220,470,180,720,290,590,380,660,260,510,430,810]
const es = ['Así sonó','Minutos','Tu canción','Tus canciones','Tu artista','Tus artistas','Tu disco','Tus discos','Géneros','Tu hora favorita','Tu día favorito','Racha','Descubrimientos','Resumen']
const en = ['Your sound','Minutes','Your song','Top songs','Your artist','Top artists','Your album','Top albums','Genres','Your favorite hour','Your favorite day','Streak','Discoveries','Summary']

export function score(summary: RecapSummary, english = false) {
  const { tracks, artists, albums, genres } = summary.top
  const pool = summary.soundtrack?.length ? summary.soundtrack : tracks.map(t => ({ ...t, genres: t.item?.genres ?? [] }))
  const discovery = summary.highlight?.track ?? summary.discoveries.topNew[0]
  const lead = tracks[0]
  const lookup = (key?: string | null) => pool.find(t => t.key === key) ?? tracks.find(t => t.key === key)
  const artist = pool.find(t => t.key !== lead?.key && t.artist.split(', ').includes(artists[0]?.name ?? ''))
    ?? lookup(artists[0]?.trackKey) ?? lead
  const album = pool.find(t => t.album === albums[0]?.name && t.artist.split(', ').includes(albums[0]?.subtitle ?? '') && t.key !== artist?.key)
    ?? lookup(albums[0]?.trackKey) ?? lead
  const genre = pool.filter(t => t.genres.includes(genres[0]?.name ?? ''))
  const used = new Set([lead?.key, artist?.key, album?.key, genre[0]?.key, discovery?.key])
  function other() {
    const next = pool.find(t => !used.has(t.key)) ?? pool.find(t => t.key !== lead?.key) ?? lead
    used.add(next?.key)
    return next
  }
  const opening = [...pool].filter(t=>t.key!==lead?.key).sort((a,b)=>b.plays-a.plays)[0] ?? lead
  used.add(opening?.key)
  const alt = genre[0] ?? other()
  const songs = [opening,opening,lead,lead,artist,artist,album,album,alt,genre[1]??alt,other(),other(),discovery??other(),lead]
  let start = 0
  return buildStorySlides(summary).map(slide => {
    const slot = order.indexOf(slide.id), song = songs[slot] ?? lead
    const duration = seconds[slot]!
    const highlight = slot === 12 ? summary.highlight : undefined
    const label = highlight ? (highlight.kind === 'loop'
      ? (english ? 'On repeat' : 'Tu canción en bucle')
      : (english ? 'Your biggest obsession' : 'Tu mayor obsesión')) : (english ? en : es)[slot]!
    const part = { ...slide, slot, start, duration, cue: highlight?.kind === 'loop' ? 620 : cuts[slot]!, label,
      title: song?.title ?? 'Openfy', artist: song?.artist ?? '', trackKey: song?.key ?? null }
    start = Math.round((start+duration)*100)/100
    return part
  })
}
export type Chapter = ReturnType<typeof score>[number]
