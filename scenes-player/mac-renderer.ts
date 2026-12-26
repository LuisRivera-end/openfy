import { gsap } from 'gsap'
import { finishPolls } from './mac-lifetime'
import { createScenesRenderer as createRenderer, type ScenesBudget, type ScenesRenderer } from '../app/lib/scenes-gl'

// This WebView owns a single stage or preview. Its paused timelines are
// advanced by the scene clock, so GSAP needs no independent animation loop.
gsap.ticker.sleep()

export function createScenesRenderer(canvas: HTMLCanvasElement, onLost: () => void, budget: ScenesBudget): ScenesRenderer | null {
  const renderer = createRenderer(canvas, onLost, budget)
  const gl = canvas.getContext('webgl2')
  function release() {
    finishPolls()
    gsap.ticker.sleep()
    if (gl && !gl.isContextLost()) gl.getExtension('WEBGL_lose_context')?.loseContext()
  }
  if (!renderer) {
    release()
    return null
  }
  return {
    ...renderer,
    dispose() {
      renderer.dispose()
      release()
    },
  }
}
