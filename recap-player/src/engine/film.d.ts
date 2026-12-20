import type { RecapSummary } from '../../../shared/types/recap'
import type { Chapter } from './score'
export interface Film {
  ready: Promise<unknown>
  paint(index: number, elapsed: number, photo?: boolean, single?: boolean): void
  dispose(): void
}
export function createFilm(canvas: HTMLCanvasElement, summary: RecapSummary, schedule: Chapter[],
  resolveImage: (src:string) => Promise<HTMLImageElement>, english: boolean): Film
