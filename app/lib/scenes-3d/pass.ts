import { Matrix4, PerspectiveCamera } from 'three'
import { gsap } from 'gsap'
import { SCENE_LIGHTING, SCENES_VERTEX, linkSceneProgram } from '../scenes-shader'
import type { ScenesPalette, WebSceneName } from '../scenes-palette'

export interface ScenePass {
  draw: (phase: number, palette: ScenesPalette, scrim: [number, number, number], mode: number, atmosphere: number,
    balance: number, bass: number, mid: number, high: number, beat: number) => void
  dispose: () => void
}

export type Subject = WebSceneName | 'eclipse'
type Landscape = Exclude<Subject, 'horizon' | 'orbit' | 'eclipse'>
type Shot = {
  sky: string
  surface?: string
  material?: string
  particles?: 'stars' | 'bubbles'
  cloudTexture?: (gl: WebGL2RenderingContext) => WebGLTexture | null
}

async function source(name: Landscape): Promise<Shot> {
  switch (name) {
    case 'aurora': return { sky: (await import('./sky')).aurora }
    case 'nebula': {
      const { nebula, cloudTexture } = await import('./sky')
      return { sky: nebula, cloudTexture, particles: 'stars' }
    }
    case 'caustics': return { sky: (await import('./sky')).caustics, particles: 'bubbles' }
    case 'prism': return { sky: (await import('./crystal')).prism }
    default: {
      const s = await import('./surfaces')
      if (name === 'relief') return { sky: s.terrainSky, surface: s.terrain, material: s.terrainMaterial }
      if (name === 'contours') return { sky: s.contourSky, surface: s.contours, material: s.contourMaterial }
      return { sky: 'vec3 shade(vec3 r,vec2 uv){return deep;}', surface: s.silk, material: s.silkMaterial }
    }
  }
}

const COMMON = `#version 300 es
precision highp float;
uniform mat4 inverseVP, vp;
uniform vec3 primary, secondary, deep, eye, uLyricScrim;
uniform vec2 res, focus, resolutionGrid;
uniform vec4 music;
uniform float time, exposure;
uniform highp int uScrimMode;
${SCENE_LIGHTING}
`

const FRAGMENT = `${COMMON}
out vec4 fragColor;
float skyStars(vec2 p,float zoom){
  vec2 a=p*vec2(169.,179.)*zoom;
  vec2 id=floor(a);
  float rnd=hash21(id);
  vec2 d=fract(a)-.22-.56*vec2(hash21(id+.61),hash21(id+.23));
  float star=exp(-dot(d,d)*158.)*smoothstep(.94,1.,rnd);
  return star*(.81+.36*sin(time*2.+rnd*1127.)+.45*music.z);
}
vec4 finishColor(vec3 c,vec2 uv){
  float horizontal = uScrimMode==0 ? .63+.37*smoothstep(.02,.69,uv.x):1.;
  float edge=1.-.29*dot(uv-.5,uv-.5);
  float grade = exposure*horizontal*edge*(.76+.24*smoothstep(.0,.18,uv.y))*(1.-.29*smoothstep(.78,1.,uv.y));
  c=1.-exp(-max(c,vec3(0.))*grade*1.32);
  c=darkenBehindLyrics(c,vec2(uv.x,1.-uv.y),deep);
  return vec4(c+(hash21(gl_FragCoord.xy)-.5)*.011,1.);
}
`

const SKY_MAIN = `
void main(){
  vec2 uv=gl_FragCoord.xy/res;
  vec4 world=inverseVP*vec4(uv*2.-1.,.5,1.);
  vec3 ray=normalize(world.xyz/world.w-eye);
  fragColor=finishColor(shade(ray,uv),uv);
}
`

const STRIP_MAIN = `
out vec3 worldPos;
out vec3 normal;
void main(){
  vec2 cell=vec2(float(gl_VertexID/2),float(gl_InstanceID+(gl_VertexID&1)));
  vec2 st=cell/resolutionGrid;
  worldPos=position(st);
  vec3 dx=position(st+vec2(.001,0.))-worldPos;
  vec3 dy=position(st+vec2(0.,.001))-worldPos;
  normal=normalize(cross(dx,dy));
  gl_Position=vp*vec4(worldPos,1.);
}
`

const MATERIAL_MAIN = `
in vec3 worldPos;
in vec3 normal;
void main(){
  vec2 uv=gl_FragCoord.xy/res;
  vec3 n=normalize(normal);
  if(dot(n,eye-worldPos)<0.) n=-n;
  fragColor=finishColor(material(worldPos,n,uv),uv);
}
`

const PARTICLES = `
out vec4 tint;
void main(){
  float id=float(gl_InstanceID);
  vec3 seed=vec3(hash21(vec2(id,2.1)),hash21(vec2(id,.37)),hash21(vec2(id,8.9)));
  float k=hash21(vec2(id,9.86));
  vec3 point;
#ifdef BUBBLES
  float rise=fract(seed.y+time*(.022+.034*k));
  point=vec3((seed.x-.5)*9.+.09*sin(time*.79+id), (rise-.5)*6., 3.8-seed.z*8.);
  float bright=sin(3.14159*rise)*(.2+.77*k);
  tint=vec4(mix(primary,vec3(.89,1.,1.),k),bright);
  float size=(2.+pow(k,9.)*24.)/(.54+seed.z*1.55);
#else
  float z=fract(seed.z-time*(.012+.008*music.x));
  point=vec3((seed.xy-.5)*vec2(18.,12.),4.6-17.*z);
  float bright=(.5+.5*sin(id+time*1.36))*(.87+music.z*.91);
  tint=vec4(mix(vec3(.66,.83,1.),vec3(1.,.83,.66),seed.x),smoothstep(.01,.14,z)*(1.-smoothstep(.66,1.,z))*(.33+bright));
  float size=(1.36+5.84*pow(k,7.))/(.46+z*1.6);
#endif
  gl_Position=vp*vec4(point,1.);
  vec2 coord=.5+.5*gl_Position.xy/gl_Position.w;
  if(uLyricScrim.y>0.){
    float mask=uScrimMode==2?smoothstep(.33,.64,coord.y):uScrimMode==1?.38:smoothstep(.24,.68,coord.x);
    tint.a*=.21+.79*mask;
  }
  gl_PointSize=max(1.,size*res.y/870.);
}
`

const SPARK = `
precision highp float;
in vec4 tint;
out vec4 fragColor;
void main(){
  vec2 q=gl_PointCoord*2.-1.;
  float d=length(q);
#ifdef BUBBLES
  float alpha=exp(-abs(d-.82)*18.)*(.58-.51*q.y)+.6*exp(-length(q+vec2(.25,.58))*8.)+.072*max(.0,1.-d);
#else
  float alpha=exp(-d*d*6.4);
#endif
  fragColor=vec4(tint.rgb*tint.a*alpha,0.);
}
`

export async function createPass(gl: WebGL2RenderingContext, name: Subject, signal: AbortSignal): Promise<ScenePass | null> {
  if (name === 'horizon' || name === 'orbit' || name === 'eclipse') {
    const { createEclipsePass } = await import('../scenes-eclipse')
    return signal.aborted ? null : createEclipsePass(gl, signal, name)
  }
  const shot = await source(name)
  if (signal.aborted) return null
  const stages: [string, string][] = [[SCENES_VERTEX, FRAGMENT + shot.sky + SKY_MAIN]]
  if (shot.surface && shot.material) stages.push([COMMON + shot.surface + STRIP_MAIN, FRAGMENT + shot.material + MATERIAL_MAIN])
  if (shot.particles) {
    const define = shot.particles === 'bubbles' ? '#define BUBBLES\n' : ''
    stages.push([COMMON + define + PARTICLES, '#version 300 es\n' + define + SPARK])
  }
  const programs = await Promise.all(stages.map(([v, f]) => linkSceneProgram(gl, v, f, signal).catch(() => null)))
  if (programs.includes(null) || signal.aborted) {
    for (const program of programs) gl.deleteProgram(program)
    return null
  }
  const clouds = shot.cloudTexture?.(gl)
  if (shot.cloudTexture && !clouds) {
    for (const program of programs) gl.deleteProgram(program)
    return null
  }
  const passes = programs.map(p => {
    const program = p!
    const loc = (key: string) => gl.getUniformLocation(program, key)
    return {
      program, clouds: loc('cloudMap'), vp: loc('vp'), inverse: loc('inverseVP'), eye: loc('eye'), res: loc('res'), focus: loc('focus'),
      primary: loc('primary'), secondary: loc('secondary'), deep: loc('deep'), time: loc('time'),
      music: loc('music'), scrim: loc('uLyricScrim'), mode: loc('uScrimMode'), exposure: loc('exposure'), grid: loc('resolutionGrid'),
    }
  })
  const terrain = name === 'relief' || name === 'contours'
  const camera = new PerspectiveCamera(terrain ? 46 : 45, 1, .08, 80)
  const vp = new Matrix4(), inverse = new Matrix4()
  const pose = { x: -.43, lift: .05, dolly: 0, roll: -.014 }
  const duration = name === 'nebula' ? 12 : name === 'velvet' ? 9 : 17
  const track = gsap.timeline({ paused: true, defaults: { ease: 'sine.inOut' } })
    .to(pose, { x: .53, lift: .19, dolly: -.44, roll: .034, duration })
    .to(pose, { x: .18, lift: -.095, dolly: .28, roll: -.027, duration: duration * 1.23 })
    .to(pose, { x: -.43, lift: .05, dolly: 0, roll: -.014, duration: duration * 1.14 })
  return {
    draw(phase, colors, scrim, mode, exposure, _balance, bass, mid, high, beat) {
      track.render(phase % track.duration(), true)
      const w = gl.drawingBufferWidth, h = gl.drawingBufferHeight
      const focus = mode === 2 ? .50 : mode === 1 ? .72 : .685
      const focalY = name === 'prism' ? (mode === 2 ? .65 : .54) : .60
      const x = pose.x * (terrain ? .75 : 1)
      const y = terrain ? (name === 'relief' ? 1.55 : 1.32) : 0
      camera.position.set(x, y + pose.lift, (5 + pose.dolly) * (name === 'prism' ? Math.max(1, h/w) : 1))
      camera.lookAt(0, terrain ? (name === 'relief' ? .73 : .29) : 0, 0)
      camera.rotateZ(terrain ? pose.roll * .27 : pose.roll)
      camera.setViewOffset(w, h, name === 'prism' ? (.5-focus)*w : 0, name === 'prism' ? (focalY-.5)*h : 0, w, h)
      camera.updateMatrixWorld()
      vp.multiplyMatrices(camera.projectionMatrix, camera.matrixWorldInverse)
      inverse.copy(vp).invert()
      for (const [index, u] of passes.entries()) {
        gl.useProgram(u.program)
        if (clouds && u.clouds) {
          gl.activeTexture(gl.TEXTURE3)
          gl.bindTexture(gl.TEXTURE_2D, clouds)
          gl.activeTexture(gl.TEXTURE0)
          gl.uniform1i(u.clouds, 3)
        }
        gl.uniformMatrix4fv(u.vp, false, vp.elements)
        gl.uniformMatrix4fv(u.inverse, false, inverse.elements)
        gl.uniform3f(u.eye, camera.position.x, camera.position.y, camera.position.z)
        gl.uniform2f(u.res, w, h)
        gl.uniform2f(u.focus, focus, focalY)
        gl.uniform3fv(u.primary, colors.primary)
        gl.uniform3fv(u.secondary, colors.secondary)
        gl.uniform3fv(u.deep, colors.deep)
        gl.uniform3fv(u.scrim, scrim)
        gl.uniform1i(u.mode, mode)
        gl.uniform4f(u.music, bass, mid, high, beat)
        gl.uniform1f(u.exposure, exposure)
        gl.uniform1f(u.time, phase)
        if (index === 0) gl.drawArrays(gl.TRIANGLES, 0, 3)
        else if (shot.surface) {
          const cols = Math.max(80, Math.min(320, Math.round(w / 5)))
          const rows = Math.max(56, Math.min(176, Math.round(h / 5)))
          gl.uniform2f(u.grid, cols, rows)
          gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, (cols+1)*2, rows)
        } else {
          const count = Math.min(12500, Math.max(600, w*h/130))
          gl.enable(gl.BLEND)
          gl.blendFunc(gl.ONE, gl.ONE)
          gl.drawArraysInstanced(gl.POINTS, 0, 1, Math.round(shot.particles === 'stars' ? count : count*.064))
          gl.disable(gl.BLEND)
        }
      }
    },
    dispose() {
      track.kill()
      if (clouds) gl.deleteTexture(clouds)
      for (const p of programs) gl.deleteProgram(p)
    },
  }
}
