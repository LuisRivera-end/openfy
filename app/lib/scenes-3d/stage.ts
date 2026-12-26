import { BIG_PICTURE_SCENES } from '../../../shared/utils/kinetic'
import type { ScenesPalette, WebSceneName } from '../scenes-palette'
import { linkSceneProgram, SCENES_VERTEX } from '../scenes-shader'
import { createPass, type ScenePass, type Subject } from './pass'

// Direct rendering for single scenes. Blends and short transitions share a final pass.
const COMPOSITE = `#version 300 es
precision highp float;
uniform sampler2D base, layer, previous;
uniform vec2 size;
uniform float weight, progress;
uniform int mode;
out vec4 fragColor;
void main(){
  vec2 uv=gl_FragCoord.xy/size;
  vec3 c=texture(base,uv).rgb;
  if(mode>0){
    vec3 s=texture(layer,uv).rgb;
    if(mode==1) c=1.-(1.-c)*(1.-s*weight);
    else if(mode==2){
      float veil=smoothstep(.10,.88,uv.x*.72+uv.y*.28);
      c=mix(c,max(c*.35+s*.92,s*.85),min(.92,weight*veil*1.15));
    }else{
      float y=1.-uv.y;
      float seam=mix(.62,.38,weight);
      c=mix(c,s,smoothstep(seam-.18,seam+.18,y));
      c+=.09*max(c,s)*exp(-abs(y-seam)*27.)*smoothstep(.08,.8,uv.x);
    }
  }
  if(progress<1.){
    float t=smoothstep(0.,1.,progress);
    float x=uv.x*.72+uv.y*.28;
    float reveal=smoothstep(x-.48,x+.48,mix(-.5,1.5,t));
    c=mix(texture(previous,uv).rgb,c,reveal);
  }
  fragColor=vec4(c,1.);
}
`

type Slot = { texture: WebGLTexture; width: number; height: number }
type Setup = { base: ScenePass; layer?: ScenePass; mode: number }

function createMixer(gl: WebGL2RenderingContext, program: WebGLProgram) {
  const framebuffer = gl.createFramebuffer()
  const buffers: Slot[] = []
  let depth: WebGLRenderbuffer | null = null
  let depthWidth = 0, depthHeight = 0
  const loc = (name: string) => gl.getUniformLocation(program, name)
  const size = loc('size'), weight = loc('weight'), progress = loc('progress'), mode = loc('mode')
  const base = loc('base'), layer = loc('layer'), previous = loc('previous')
  function bind(index: number) {
    const w = gl.drawingBufferWidth, h = gl.drawingBufferHeight
    gl.activeTexture(gl.TEXTURE0 + index)
    let slot = buffers[index]
    if (!slot) {
      const texture = gl.createTexture()
      if (!texture) throw Error('Cannot allocate scene texture')
      slot = buffers[index] = { texture, width: 0, height: 0 }
      gl.bindTexture(gl.TEXTURE_2D, texture)
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR)
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
    } else gl.bindTexture(gl.TEXTURE_2D, slot.texture)
    if (slot.width !== w || slot.height !== h) {
      // The opaque default framebuffer has no alpha channel to copy on ANGLE.
      const format = index === 2 ? gl.RGB : gl.RGBA
      gl.texImage2D(gl.TEXTURE_2D, 0, format, w, h, 0, format, gl.UNSIGNED_BYTE, null)
      slot.width = w
      slot.height = h
    }
    return slot.texture
  }
  return {
    capture() {
      gl.bindFramebuffer(gl.FRAMEBUFFER, null)
      bind(2)
      gl.copyTexSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 0, 0, gl.drawingBufferWidth, gl.drawingBufferHeight)
    },
    target(index: number, needsDepth = false) {
      if (!framebuffer) throw Error('Cannot allocate scene framebuffer')
      gl.bindFramebuffer(gl.FRAMEBUFFER, framebuffer)
      gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, bind(index), 0)
      // Allocate one shared depth attachment only for solid studio models.
      if (needsDepth) {
        depth ??= gl.createRenderbuffer()
        if (!depth) throw Error('Cannot allocate scene depth')
        if (depthWidth !== gl.drawingBufferWidth || depthHeight !== gl.drawingBufferHeight) {
          depthWidth = gl.drawingBufferWidth
          depthHeight = gl.drawingBufferHeight
          gl.bindRenderbuffer(gl.RENDERBUFFER, depth)
          gl.renderbufferStorage(gl.RENDERBUFFER, gl.DEPTH_COMPONENT24, depthWidth, depthHeight)
          gl.bindRenderbuffer(gl.RENDERBUFFER, null)
        }
      }
      if (depth) gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, needsDepth ? depth : null)
      if (gl.checkFramebufferStatus(gl.FRAMEBUFFER) !== gl.FRAMEBUFFER_COMPLETE) throw Error('Incomplete scene framebuffer')
    },
    combine(blend: number, balance: number, fade: number) {
      gl.bindFramebuffer(gl.FRAMEBUFFER, null)
      gl.useProgram(program)
      gl.uniform2f(size, gl.drawingBufferWidth, gl.drawingBufferHeight)
      gl.uniform1f(weight, balance)
      gl.uniform1f(progress, fade)
      gl.uniform1i(mode, blend)
      gl.uniform1i(base, 0)
      gl.uniform1i(layer, blend ? 1 : 0)
      gl.uniform1i(previous, fade < 1 ? 2 : 0)
      gl.drawArrays(gl.TRIANGLES, 0, 3)
      gl.activeTexture(gl.TEXTURE0)
    },
    dispose() {
      gl.bindFramebuffer(gl.FRAMEBUFFER, null)
      gl.activeTexture(gl.TEXTURE0)
      gl.deleteFramebuffer(framebuffer)
      gl.deleteRenderbuffer(depth)
      for (const slot of buffers) if (slot) gl.deleteTexture(slot.texture)
      gl.deleteProgram(program)
    },
  }
}

export function createStage(gl: WebGL2RenderingContext) {
  const controller = new AbortController()
  const cache = new Map<Subject, Promise<ScenePass | null>>()
  let active: Setup | undefined
  let generation = 0
  let mixing: Promise<ReturnType<typeof createMixer> | null> | undefined
  let mixer: ReturnType<typeof createMixer> | undefined
  let capture = false, fade = 1
  function load(name: Subject) {
    const result = cache.get(name) ?? createPass(gl, name, controller.signal).catch(() => null)
    cache.delete(name)
    cache.set(name, result)
    return result
  }
  function composite() {
    return mixing ??= linkSceneProgram(gl, SCENES_VERTEX, COMPOSITE, controller.signal).then(program =>
      program ? createMixer(gl, program) : null)
  }
  return {
    get ready() { return !!active },
    async select(base: Subject, overlay: WebSceneName, blend: number, transition: boolean) {
      const ticket = ++generation
      const eclipse = base === 'horizon' && overlay === 'orbit' && blend === 1
      const separate = blend > 0 && !eclipse
      const blendFrames = !!active && transition
      const [primary, layer, composition] = await Promise.all([
        load(eclipse ? 'eclipse' : base),
        separate ? load(overlay) : undefined,
        separate || blendFrames ? composite() : undefined,
      ])
      const mix = composition ?? (primary?.needsDepth ? await composite() : undefined)
      if (ticket !== generation || controller.signal.aborted) return false
      if (!primary || (separate && !layer) || ((separate || blendFrames || primary.needsDepth) && !mix)) return false
      // Keep the current pair and two recently used programs for quick comparisons.
      while (cache.size > 4) {
        const key = cache.keys().next().value!
        void cache.get(key)!.then(pass => pass?.dispose())
        cache.delete(key)
      }
      mixer = mix ?? mixer
      capture = blendFrames
      fade = blendFrames ? 0 : 1
      active = { base: primary, layer: layer ?? undefined, mode: separate ? blend : 0 }
      return true
    },
    draw(dt: number, animate: boolean, phase: number, colors: ScenesPalette, scrim: [number, number, number],
      layout: number, exposure: number, balance: number, bass: number, mid: number, high: number, beat: number) {
      if (!active) return
      if (capture && animate) mixer!.capture()
      capture = false
      fade = animate ? Math.min(1, fade + dt / BIG_PICTURE_SCENES.sceneFadeMs) : 1
      const mix = active.layer || fade < 1 || active.base.needsDepth
      if (mix) mixer!.target(0, active.base.needsDepth)
      active.base.draw(phase, colors, scrim, layout, exposure, balance, bass, mid, high, beat)
      if (active.layer) {
        mixer!.target(1)
        active.layer.draw(phase*.94+2.7, { ...colors, primary: colors.secondary, secondary: colors.primary },
          scrim, layout, exposure, balance, bass, mid, high, beat)
      }
      if (mix) mixer!.combine(active.mode, balance, fade)
    },
    dispose() {
      generation++
      controller.abort()
      active = undefined
      for (const task of cache.values()) void task.then(pass => pass?.dispose())
      cache.clear()
      if (mixer) mixer.dispose()
      else if (mixing) void mixing.then(value => value?.dispose()).catch(() => {})
    },
  }
}
export type SpatialStage = ReturnType<typeof createStage>
