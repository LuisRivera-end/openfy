type Call = (method: string, ...args: unknown[]) => Promise<unknown>
let call: Call
export function connectRecords(fn: Call) { call = fn }
export const readSecure = <T>(name: string) => call('read', name) as Promise<T | undefined>
export const writeSecure = (name: string, value: unknown) => call('write', name, value)
export const erase = (name: string) => call('erase', name)
export const cachePut = (id: string, value: unknown) => writeSecure('media:' + id, value)
