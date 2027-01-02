// The session runs inside Openfy's Node process. Only the WinUI host opens the protected store.
type Request = (action: string, body: object) => Promise<unknown>
let request: Request
export function attachStore(call: Request) { request = call }
export const readSecure = <T>(name: string) => request('record', { op: 'read', name }) as Promise<T | undefined>
export const writeSecure = (name: string, value: unknown) => request('record', { op: 'write', name, value })
export const erase = (name: string) => request('record', { op: 'delete', name })
export const purge = (name: string) => request('record', { op: 'purge', name })
export const cachePut = (id: string, value: unknown) => writeSecure('media:' + id, value)
