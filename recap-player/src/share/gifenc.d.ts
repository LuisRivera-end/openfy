declare module 'gifenc' {
  export function GIFEncoder(): {
    writeFrame(data: Uint8Array, width: number, height: number, opts: {palette:number[][]; delay:number; repeat:number}):void
    finish():void
    bytes():Uint8Array<ArrayBuffer>
  }
  export function quantize(data: Uint8ClampedArray, count:number):number[][]
  export function applyPalette(data: Uint8ClampedArray, palette:number[][]): Uint8Array
}
