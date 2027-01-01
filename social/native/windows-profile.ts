import { ref, watch } from 'vue'
import type { SocialController } from '../client/controller'
import { fetchFrames } from '../client/media'

// Only the owner's presentation belongs in the Windows shell. Keep authentication,
// playback and the rest of the account inside the existing WebView.
export function windowsProfile(client: SocialController, send: (action: string, body: object) => void) {
  const s = client.state
  const expanded = ref(false)
  watch(() => {
    const me = s.me
    return JSON.stringify(me ? {
      owner: me.id, name: me.name, handle: me.handle, bio: me.bio, visibility: me.visibility,
      anthem: me.anthem, anthemStart: me.anthem?.start ?? 0, color: me.mood?.color, avatar: me.avatar?.id, banner: me.banner?.id,
      connected: s.online && !s.lost,
    } : {})
  }, value => send('identity', JSON.parse(value)), { immediate: true })

  for (const kind of ['avatar', 'banner'] as const) {
    let delivered = ''
    watch([() => s.me?.id, () => s.me?.[kind]?.id, () => s.generation, () => s.foreground && s.online,
      () => kind === 'avatar' || expanded.value], async ([owner, id, generation, active, needed], _, cleanup) => {
      if (!owner || !id) { delivered = ''; return }
      const key = [generation, owner, id].join('/')
      if (!active || !needed || key === delivered) return
      let current = true
      cleanup(() => { current = false })
      try {
        const jpeg = (await fetchFrames(client, owner, id, kind))?.parts[0]
        if (current && jpeg && s.me?.id === owner && s.me[kind]?.id === id) {
          send('portrait', { owner, kind, id, jpeg })
          delivered = key
        }
      } catch { /* Keep initials or the profile colour until the next visit. */ }
    }, { immediate: true })
  }
  return expanded
}
