// The published types only describe the entry that also draws, which needs a canvas or the file system.
declare module 'qrcode/lib/core/qrcode' {
  export function create(data: string, options?: { errorCorrectionLevel?: 'L'|'M'|'Q'|'H' }): { modules: { size: number, data: Uint8Array } }
}
