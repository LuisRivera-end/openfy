export type SocialTarget = { kind: 'profile' | 'playlist', id: string }
export function reference(kind: SocialTarget['kind'], id: string) {
  if (!/^[a-f0-9]{32}$/.test(id)) throw new Error('Referencia de Openfy no válida.')
  return 'openfy-' + kind + ':v1:' + id
}
export function parseReference(value: string, service = ''): SocialTarget | undefined {
  // Never derive the server to contact or a login credential from a shared link.
  const raw = value.trim()
  const prefix = service ? service + '/open#' : ''
  const body = prefix && raw.startsWith(prefix) ? raw.slice(prefix.length) : raw
  const parts = /^openfy-(profile|playlist):v1:([a-f0-9]{32})$/.exec(body) ||
    /^openfy-social:\/\/(profile|playlist)\/([a-f0-9]{32})$/.exec(body)
  if (parts) return { kind: parts[1] as SocialTarget['kind'], id: parts[2]! }
}
export function shareText(origin: string, kind: SocialTarget['kind'], id: string) {
  return (origin.startsWith('https://') ? origin + '/open#' : '') + reference(kind, id)
}
