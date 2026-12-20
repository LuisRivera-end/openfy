import {
  AMBIENT,
  ambientFade,
  ambientMeanLuma,
  ambientPaletteTexture,
  ambientScrim,
} from '../../../shared/utils/ambient'
import { loadImageElement } from '../core/artwork'
import type { StoryTone } from '../core/format'
import { TONE_PALETTES } from './palettes'

/**
 * Fluid-artwork backdrop for the standalone recap player.
 * GLSL twin of app/lib/ambient-gl.ts without audioGraph or Big Picture preview regions.
 */
const vertexSource = `#version 300 es
out vec2 uv;
void main() { uv = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2); gl_Position = vec4(uv * vec2(2, -2) + vec2(-1, 1), 0, 1); }`

const fragmentSource = `#version 300 es
precision highp float;
uniform sampler2D previousArt, currentArt;
uniform vec4 v, look, grading; // v=(phase,bass,mid,high) look=(aspect,mix,scrim,lyricsScrim) grading=(floor,ceiling,saturation,size)
in vec2 uv; out vec4 color;
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) { vec2 i = floor(p), f = fract(p), u = f * f * (3. - 2. * f); return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + 1.), u.x), u.y); }
float fbm(vec2 p) { return noise(p) * .65 + noise(p * 2.03 + 17.1) * .35; }
vec2 spin(vec2 p, float a) { float s = sin(a), c = cos(a); return vec2(c * p.x - s * p.y, s * p.x + c * p.y); }
vec3 tap(sampler2D art, vec2 at, float lod) { float res = grading.w / exp2(lod); vec2 x = at * res + .5, i = floor(x), f = x - i; f = f * f * (3. - 2. * f); return textureLod(art, (i + f - .5) / res, lod).rgb; }
vec3 sampleArt(sampler2D art, vec2 a, vec2 b) { return (tap(art, a, 2.) + tap(art, b, 3.)) * .5; }
vec3 grade(vec3 c) { float l = dot(c, vec3(.2126, .7152, .0722)); return clamp(mix(grading.x, grading.y, l) + (c - l) * grading.z, 0., 1.); }
void main() {
  vec2 p = (uv * 2. - 1.) * vec2(look.x, 1) / max(1., look.x * .8);
  float t = v.x, w = .62 + v.y * .45;
  p /= 1. + v.y * .05;
  vec2 q = p + w * (vec2(fbm(p * 1.3 + t * .11), fbm(p * 1.3 + vec2(5.2, 1.3) - t * .09)) - .5);
  q += w * .6 * (vec2(fbm(q * 2.1 - t * .07 + 3.7), fbm(q * 2.1 + t * .08 + 9.1)) - .5);
  vec2 a = spin(q, t * .07) / 1.6 * .5 + .5, b = spin(q, -t * .05 + 1.7) / 2.2 * .5 + .5;
  vec3 c = mix(sampleArt(previousArt, a, b), sampleArt(currentArt, a, b), look.y);
  c = grade(c) * (.96 + v.w * .08);
  c *= 1. - clamp(look.z + look.w * smoothstep(.15, .85, uv.x), 0., 1.);
  c += (hash(gl_FragCoord.xy) + hash(gl_FragCoord.xy + 19.19) - 1.) / 255.;
  color = vec4(clamp(c, 0., 1.), 1);
}`

export interface BackdropController {
  setTone(tone: StoryTone): void
  setArtwork(url: string | null, fallbackTone: StoryTone): void
  setPlaying(playing: boolean): void
  setReduced(reduced: boolean): void
  dispose(): void
}

interface BackdropBudget {
  maxFps: number
  motion: number
  resolution: number
}

const MAX_CACHED_TEXTURES = 12

function readBudget(): BackdropBudget {
  if (typeof window === 'undefined') {
    return { maxFps: 60, motion: 1, resolution: 0.5 }
  }
  const coarse = typeof window.matchMedia === 'function'
    && window.matchMedia('(pointer: coarse)').matches
  const compact = coarse || window.innerWidth < 768
  if (compact) {
    return { maxFps: 30, motion: 0.7, resolution: 0.75 }
  }
  return { maxFps: 60, motion: 1, resolution: 0.5 * (window.devicePixelRatio || 1) }
}

function toneCssGradient(tone: StoryTone): string {
  const palette = TONE_PALETTES[tone]
  return [
    `radial-gradient(120% 62% at 18% 8%, ${palette.bgTop} 0%, transparent 70%)`,
    `radial-gradient(105% 58% at 88% 92%, ${palette.bgOrb} 0%, transparent 72%)`,
    `linear-gradient(172deg, ${palette.bgMid} 0%, ${palette.bgBot} 100%)`,
  ].join(', ')
}

function tonePalettePixels(tone: StoryTone): Uint8ClampedArray {
  const palette = TONE_PALETTES[tone]
  return ambientPaletteTexture([palette.bgTop, palette.bgOrb, palette.bgBot], AMBIENT.textureSize)
}

async function decodeArtworkPixels(url: string): Promise<Uint8ClampedArray | null> {
  if (typeof document === 'undefined') return null
  try {
    const img = await loadImageElement(url, true)
    const size = AMBIENT.textureSize
    const canvas = document.createElement('canvas')
    canvas.width = size
    canvas.height = size
    const ctx = canvas.getContext('2d', { willReadFrequently: true })
    if (!ctx) return null
    ctx.drawImage(img, 0, 0, size, size)
    return new Uint8ClampedArray(ctx.getImageData(0, 0, size, size).data)
  } catch {
    return null
  }
}

function createWebGLProgram(gl: WebGL2RenderingContext): WebGLProgram | null {
  const compile = (type: number, source: string): WebGLShader => {
    const shader = gl.createShader(type)
    if (!shader) throw new Error('Unable to create WebGL2 shader')
    gl.shaderSource(shader, source)
    gl.compileShader(shader)
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) {
      const log = gl.getShaderInfoLog(shader) || 'Shader compilation failed'
      gl.deleteShader(shader)
      throw new Error(log)
    }
    return shader
  }

  let vertex: WebGLShader | null = null
  let fragment: WebGLShader | null = null
  let program: WebGLProgram | null = null
  try {
    vertex = compile(gl.VERTEX_SHADER, vertexSource)
    fragment = compile(gl.FRAGMENT_SHADER, fragmentSource)
    program = gl.createProgram()
    if (!program) throw new Error('Unable to create WebGL2 program')
    gl.attachShader(program, vertex)
    gl.attachShader(program, fragment)
    gl.linkProgram(program)
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
      throw new Error(gl.getProgramInfoLog(program) || 'Program link failed')
    }
    gl.deleteShader(vertex)
    gl.deleteShader(fragment)
    return program
  } catch {
    if (vertex) gl.deleteShader(vertex)
    if (fragment) gl.deleteShader(fragment)
    if (program) gl.deleteProgram(program)
    return null
  }
}

/** Mounts a WebGL2 fluid ambient canvas with an automatic CSS gradient fallback. */
export function createBackdropController(container: HTMLElement): BackdropController {
  const canvas = document.createElement('canvas')
  canvas.setAttribute('aria-hidden', 'true')
  canvas.style.position = 'absolute'
  canvas.style.inset = '0'
  canvas.style.width = '100%'
  canvas.style.height = '100%'
  canvas.style.display = 'block'
  canvas.style.pointerEvents = 'none'

  let activeTone: StoryTone = 'emerald'
  let playing = false
  let reduced = false
  let disposed = false
  let lost = false
  let artworkGen = 0
  let current = 0
  let fadeStart = -Infinity
  let scrim: number = AMBIENT.scrimMin
  let phase = 0
  let speed = 0
  let last = 0
  let frame = 0
  let budget = readBudget()

  const pixelCache = new Map<string, Uint8ClampedArray>()

  const applyCssFallback = (tone: StoryTone) => {
    activeTone = tone
    container.style.background = toneCssGradient(tone)
  }

  applyCssFallback(activeTone)

  let gl: WebGL2RenderingContext | null = null
  let program: WebGLProgram | null = null
  let textures: WebGLTexture[] = []
  let locations: {
    v: WebGLUniformLocation | null
    look: WebGLUniformLocation | null
    grading: WebGLUniformLocation | null
    previous: WebGLUniformLocation | null
    current: WebGLUniformLocation | null
  } | null = null

  const size = AMBIENT.textureSize

  const upload = (texture: WebGLTexture, pixels: Uint8ClampedArray) => {
    if (!gl) return
    gl.bindTexture(gl.TEXTURE_2D, texture)
    gl.texImage2D(
      gl.TEXTURE_2D,
      0,
      gl.RGBA8,
      size,
      size,
      0,
      gl.RGBA,
      gl.UNSIGNED_BYTE,
      new Uint8Array(pixels.buffer, pixels.byteOffset, pixels.byteLength),
    )
    gl.generateMipmap(gl.TEXTURE_2D)
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR)
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR)
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.MIRRORED_REPEAT)
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.MIRRORED_REPEAT)
  }

  try {
    const context = canvas.getContext('webgl2', {
      alpha: false,
      antialias: false,
      depth: false,
      stencil: false,
      powerPreference: 'low-power',
      preserveDrawingBuffer: false,
    })
    if (context) {
      const compiled = createWebGLProgram(context)
      if (compiled) {
        gl = context
        program = compiled
        locations = {
          v: gl.getUniformLocation(program, 'v'),
          look: gl.getUniformLocation(program, 'look'),
          grading: gl.getUniformLocation(program, 'grading'),
          previous: gl.getUniformLocation(program, 'previousArt'),
          current: gl.getUniformLocation(program, 'currentArt'),
        }
        const t0 = gl.createTexture()
        const t1 = gl.createTexture()
        if (t0 && t1) {
          textures = [t0, t1]
          const initialPixels = tonePalettePixels(activeTone)
          upload(t0, initialPixels)
          upload(t1, initialPixels)
          scrim = ambientScrim(ambientMeanLuma(initialPixels))
        } else {
          if (t0) gl.deleteTexture(t0)
          if (t1) gl.deleteTexture(t1)
          gl.deleteProgram(program)
          gl = null
          program = null
          locations = null
        }
      }
    }
  } catch {
    gl = null
    program = null
    locations = null
  }

  const useCssOnly = () => {
    canvas.style.display = 'none'
    container.dataset.backdropMode = 'css'
  }

  const draw = (now: number) => {
    frame = 0
    if (disposed || lost || !gl || !program || !locations) return
    const interval = budget.maxFps > 0 ? 1000 / budget.maxFps - 2 : 0
    if (interval && last && now - last < interval) {
      schedule()
      return
    }
    const dt = last ? Math.min(0.1, Math.max(0, (now - last) / 1000)) : 0
    last = now

    const shouldAnimate = playing && !reduced
    if (reduced) {
      speed = 0
    } else {
      speed += ((shouldAnimate ? 1 : 0) - speed) * (1 - Math.exp(-dt / 0.6))
      phase += dt * speed * AMBIENT.motionSpeed * budget.motion
    }
    const mix = reduced ? 1 : ambientFade((now - fadeStart) / 1000)

    gl.viewport(0, 0, canvas.width, canvas.height)
    gl.useProgram(program)
    gl.activeTexture(gl.TEXTURE0)
    gl.bindTexture(gl.TEXTURE_2D, textures[current ^ 1]!)
    gl.uniform1i(locations.previous, 0)
    gl.activeTexture(gl.TEXTURE1)
    gl.bindTexture(gl.TEXTURE_2D, textures[current]!)
    gl.uniform1i(locations.current, 1)
    gl.uniform4f(locations.v, phase, 0, 0, 0)
    gl.uniform4f(locations.look, canvas.width / Math.max(1, canvas.height), mix, scrim, 0)
    gl.uniform4f(locations.grading, AMBIENT.lumaFloor, AMBIENT.lumaCeiling, AMBIENT.saturation, size)
    gl.drawArrays(gl.TRIANGLES, 0, 3)

    if (!reduced && (shouldAnimate || mix < 1 || speed > 0.002)) {
      schedule()
    } else {
      last = 0
    }
  }

  const schedule = () => {
    if (!frame && !disposed && !lost && gl) {
      frame = requestAnimationFrame(draw)
    }
  }

  const applyPixels = (pixels: Uint8ClampedArray, instant: boolean) => {
    if (!gl || lost || textures.length < 2) return
    current ^= 1
    upload(textures[current]!, pixels)
    scrim = ambientScrim(ambientMeanLuma(pixels))
    fadeStart = instant || reduced ? -Infinity : performance.now()
    schedule()
  }

  const resize = () => {
    if (disposed || !gl || lost) return
    budget = readBudget()
    const width = Math.max(1, canvas.clientWidth || container.clientWidth)
    const height = Math.max(1, canvas.clientHeight || container.clientHeight)
    const scale = Math.min(budget.resolution, 1280 / width, 720 / height)
    canvas.width = Math.max(1, Math.round(width * scale))
    canvas.height = Math.max(1, Math.round(height * scale))
    schedule()
  }

  const onContextLost = (event: Event) => {
    event.preventDefault()
    lost = true
    if (frame) {
      cancelAnimationFrame(frame)
      frame = 0
    }
    useCssOnly()
  }

  let resizeObserver: ResizeObserver | null = null

  if (gl) {
    container.dataset.backdropMode = 'webgl2'
    container.prepend(canvas)
    canvas.addEventListener('webglcontextlost', onContextLost)
    resize()
    if (typeof ResizeObserver !== 'undefined') {
      resizeObserver = new ResizeObserver(resize)
      resizeObserver.observe(container)
    }
    if (typeof window !== 'undefined') {
      window.addEventListener('resize', resize, { passive: true })
    }
  } else {
    useCssOnly()
  }

  return {
    setTone(tone) {
      if (disposed) return
      artworkGen++
      applyCssFallback(tone)
      if (gl && !lost) {
        applyPixels(tonePalettePixels(tone), false)
      }
    },
    setArtwork(url, fallbackTone) {
      if (disposed) return
      const own = ++artworkGen
      applyCssFallback(fallbackTone)
      if (!gl || lost) return

      const source = url?.trim() ?? ''
      if (!source) {
        applyPixels(tonePalettePixels(fallbackTone), false)
        return
      }

      const cached = pixelCache.get(source)
      if (cached) {
        pixelCache.delete(source)
        pixelCache.set(source, cached)
        applyPixels(cached, false)
        return
      }

      void decodeArtworkPixels(source).then((pixels) => {
        if (disposed || lost || own !== artworkGen) return
        if (pixels) {
          pixelCache.set(source, pixels)
          if (pixelCache.size > MAX_CACHED_TEXTURES) {
            const oldest = pixelCache.keys().next().value
            if (oldest !== undefined) pixelCache.delete(oldest)
          }
          applyPixels(pixels, false)
        } else {
          applyCssFallback(fallbackTone)
          applyPixels(tonePalettePixels(fallbackTone), false)
        }
      })
    },
    setPlaying(value) {
      if (disposed) return
      playing = value
      schedule()
    },
    setReduced(value) {
      if (disposed) return
      reduced = value
      if (reduced) {
        speed = 0
        last = 0
      }
      schedule()
    },
    dispose() {
      disposed = true
      artworkGen++
      if (frame) {
        cancelAnimationFrame(frame)
        frame = 0
      }
      resizeObserver?.disconnect()
      resizeObserver = null
      if (typeof window !== 'undefined') {
        window.removeEventListener('resize', resize)
      }
      canvas.removeEventListener('webglcontextlost', onContextLost)
      if (gl) {
        for (const texture of textures) gl.deleteTexture(texture)
        if (program) gl.deleteProgram(program)
      }
      textures = []
      program = null
      locations = null
      gl = null
      pixelCache.clear()
      canvas.remove()
    },
  }
}
