import { configureAudioCache, searchYouTubeMusic, resolveYouTubeAudio, youtubeSession } from '../../server/utils/youtube-music'
import { recognizeMatch } from './recognize'
import { spotifyMatch } from './spotify'
import {
  searchYouTubeArtists,
  searchYouTubeAlbums,
  searchYouTubeVideos,
  getYouTubeArtist,
  getYouTubeAlbum,
  getYouTubeArtistSongs,
  getYouTubeArtistReleases,
  getYouTubeArtistVideos,
  getYouTubeDiscoveryArtist,
} from '../../server/utils/youtube-catalog'
import { resolveMusicVideo, resolveYouTubeVideo } from '../../server/utils/youtube-video'

// The Android audio runtime alone exposes this bridge. Session caching remains disabled.
if (typeof globalThis.__audioCache === 'function') {
  configureAudioCache({
    cache_dir: '',
    async get(key) {
      const encoded = globalThis.__audioCache('get', key, '')
      if (!encoded) return undefined
      const binary = atob(encoded)
      const bytes = new Uint8Array(binary.length)
      for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i)
      return bytes.buffer
    },
    async set(key, value) {
      if (value.byteLength <= 512 * 1024)
        globalThis.__audioCache('set', key, globalThis.__bytes64(Array.from(new Uint8Array(value))))
    },
    async remove(key) { globalThis.__audioCache('remove', key, '') },
  })
}

globalThis.openfy = {
  prepareAudio: async () => { await youtubeSession(); return { ok: true } },
  probe: async () => { const session = await youtubeSession(); const result = await session.music.search('Daft Punk Get Lucky',{ type:'song' }); return { ok:Boolean(result) } },
  probeAudio: async (p: any) => { const session=await youtubeSession(true); const info=await session.getBasicInfo(p.id,{ client:'VISIONOS' });
    const format=info.streaming_data?.adaptive_formats?.find(f => f.has_audio && !f.has_video && f.mime_type.startsWith('audio/mp4'));
    if(!format) throw new Error('No AAC format'); await format.decipher(session.session.player); return { ok:true }; },
  // Supports kind === 'videos' alongside the dedicated searchVideos entrypoint.
  search: (p: any) => p.kind === 'artists' ? searchYouTubeArtists(p.query,p.cursor) : p.kind === 'albums'
    ? searchYouTubeAlbums(p.query,p.cursor) : p.kind === 'videos'
    ? searchYouTubeVideos(p.query,p.cursor) : searchYouTubeMusic(p.query,p.cursor),
  searchSuggestions: async (p: any) => {
    const query = typeof p?.query === 'string' ? p.query.trim() : ''
    if (!query) return []
    const sections = await (await youtubeSession()).music.getSearchSuggestions(query)
    const seen = new Set<string>()
    const out: string[] = []
    for (const section of sections || []) {
      for (const item of section?.contents || []) {
        const text = (item as any)?.suggestion?.toString?.().trim() || ''
        if (!text) continue
        const key = text.toLocaleLowerCase('es')
        if (seen.has(key)) continue
        seen.add(key)
        out.push(text)
      }
    }
    return out
  },
  searchVideos: (p: any) => searchYouTubeVideos(p.query, p.cursor),
  artistVideos: (p: any) => getYouTubeArtistVideos(p.id, p.cursor),
  resolveMusicVideo: (p: any) => resolveMusicVideo(p.song),
  resolve: async (p: any) => {
    const audio=await resolveYouTubeAudio(p.id,Boolean(p.renew))
    const url=new URL(audio.url)
    // Expiring signatures/CDN hosts may change. These fields identify the encoded resource.
    const itag=url.searchParams.get('itag'), modified=url.searchParams.get('lmt')
    return {...audio,resource:itag && modified && audio.bytes ? `${p.id}:${itag}:${modified}:${audio.bytes}:${audio.mime}` : null}
  },
  resolveVideo: async (p: any) => {
    const v = await resolveYouTubeVideo(p.id, p.quality === 360 ? 360 : 1080, Boolean(p.renew))
    const url = new URL(v.url)
    // Expiring signatures/CDN hosts may change. These fields identify the encoded resource.
    const itag = url.searchParams.get('itag'), modified = url.searchParams.get('lmt')
    return { ...v, resource: itag && modified && v.bytes ? `${p.id}:${itag}:${modified}:${v.bytes}:${v.mime}` : null }
  },
  artist: (p: any) => getYouTubeArtist(p.id), album: (p: any) => getYouTubeAlbum(p.id),
  artistSongs: (p: any) => getYouTubeArtistSongs(p.id,p.cursor),
  artistReleases: (p: any) => getYouTubeArtistReleases(p.id,p.kind,p.cursor),
  recommendations: async (p: any) => {
    const reference=p.seed.artistRefs?.[0] || { id:null,name:p.seed.artists[0] }
    const seed=await getYouTubeDiscoveryArtist(reference)
    const groups=await Promise.all(seed.similar.slice(0,2).map(getYouTubeDiscoveryArtist))
    const excluded=new Set(p.excluded || [])
    const songs=[...new Map(groups.flatMap(group=>group.songs).filter(song=>!excluded.has(song.videoId)).map(song=>[song.videoId,song])).values()].slice(0,12)
    const year=Number.isInteger(p.year) ? Number(p.year) : new Date().getFullYear()
    const albums=[...new Map([seed,...groups].flatMap(group=>group.releases)
      .filter(album=>album.year !== null && album.year >= year-1 && album.year <= year)
      .map(album=>[album.id,album])).values()]
      .sort((left,right)=>(right.year ?? 0)-(left.year ?? 0)).slice(0,24)
    return { songs,albums }
  },
  lyrics: async (p: any) => {
    const result = await (await youtubeSession()).music.getLyrics(p.id)
    return { plainText:result?.description.toString().trim() || '', attribution:result?.footer?.toString() || 'YouTube Music' }
  },
  spotifyMatch,
  recognizeMatch,
}
