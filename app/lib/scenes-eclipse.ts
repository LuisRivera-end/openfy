import { Matrix3, Matrix4, Object3D, PerspectiveCamera } from 'three'
import { gsap } from 'gsap'
import type { ScenePass } from './scenes-3d/pass'
import { linkSceneProgram, SCENE_LIGHTING, SCENES_VERTEX } from './scenes-shader'

// Analytic sphere, ring plane and water share one perspective camera with the instanced dust.
// A full-screen triangle avoids depth textures, an HDR buffer or a second WebGL context.
const COMMON = `
precision highp float;
uniform vec3 uEye, uPrimary, uSecondary, uDeep, uLyricScrim;
uniform vec2 uRes;
uniform vec4 uDisc; // screen centre, projected radius, ocean horizon
uniform mat3 uRing;
uniform vec4 uMusic;
uniform float uTime, uBalance;
uniform int uScrimMode;

float hash1(float p) {
  p = fract(p * .1031);
  p *= p + 33.33;
  return fract(p * (p + p));
}

// Return the distance to the near intersection or infinity on a miss.
float planet(vec3 ray) {
  float b = -dot(uEye, ray);
  float h = 1.0 - dot(uEye, uEye) + b * b;
  return h < 0.0 ? 1e3 : b - sqrt(h);
}
`

const ECLIPSE_SKY = `#version 300 es
${COMMON}
uniform mat4 uInverse;
uniform float uExposure;
out vec4 fragColor;
${SCENE_LIGHTING}

float bell(float x) { return exp(-x*x); }
float band(float x, float a, float b, float aa) {
  return smoothstep(a-aa,a+aa,x) * (1.0-smoothstep(b-aa,b+aa,x));
}

vec3 annulus(vec3 col, vec3 ray, float hit, vec3 sun, vec3 fire) {
  vec3 normal = uRing[1];
  float denominator = dot(ray,normal);
  if (abs(denominator) < .001) return col;
  float t = -dot(uEye,normal) / denominator;
  if (t < 0.0 || t > hit) return col;
  vec3 point = uEye + ray*t;
  float r = length(point);
  if (r < 1.06 || r > 2.62) return col;
  float aa = 4.0/uRes.y;
  float f = vnoise(vec2(r*125.0,1.2))*.74 + vnoise(vec2(r*38.0,29.0))*.26;
  float spokes = .72 + .28*fbm2(point.xz*3.0 - uTime*.023);
  float veins = mix(.15,1.0,f) * spokes;
  float bands = band(r,1.32,1.855,aa)*(.10+.55*veins);
  bands *= 1.0 - band(r,1.53,1.56,aa)*.91;
  bands += band(r,1.89,2.04,aa)*(.045+.33*veins);
  bands += band(r,2.07,2.27,aa)*.24*veins;
  float filaments = .48*bell((r-1.36)/.008) + .85*bell((r-1.845)/.014)
    + .32*bell((r-1.898)/.009) + .18*bell((r-2.266)/.009);
  float mist = .15*bell((r-1.83)/.24) + .055*bell((r-1.66)/.54);
  float arc = smoothstep(-.45,1.2,point.x) * .55 + .45;
  float eclipse = smoothstep(-.45,.2,point.x+point.z*.95);
  vec3 source = mix(fire,sun,.36+.52*veins) * (bands + filaments) + fire*mist;
  return col + source * (.26 + 1.34*uBalance) * (.24 + arc*eclipse) * (1.0+uMusic.y*.28);
}

void main() {
  vec2 ndc = gl_FragCoord.xy / uRes;
  vec2 uv = vec2(ndc.x,1.0-ndc.y);
  float aspect = uRes.x/uRes.y;
  vec4 world = uInverse * vec4(ndc*2.0-1.0,.5,1.0);
  vec3 ray = normalize(world.xyz/world.w-uEye);
  float hit = planet(ray);
  vec2 p = vec2((uv.x-uDisc.x)*aspect, uDisc.y-uv.y);
  float r = length(p);
  vec2 dir = p/max(.0001,r);
  float radius = uDisc.z;
  float edge = r-radius;
  float outside = max(edge,0.0);
  float time = uTime;
  float energy = 1.0 + uMusic.x*.18 + uMusic.w*.23;
  vec3 gold = max(uPrimary,vec3(.016));
  vec3 fire = mix(gold,uSecondary,.72);
  vec3 sun = mix(gold,vec3(1.,.97,.92),.72);
  vec3 night = mix(vec3(.011,.018,.047),uDeep,.4);
  float horizon = uDisc.w;
  float sea = uv.y-horizon;
  vec3 col;
#ifdef ORBIT
  vec3 starLight=normalize(vec3(-.78,.45,.23));
  float mist=fbm3((p+ray.xy*.3)*3.+vec2(time*.014,1.));
  float belt=exp(-abs(p.x*.35+p.y+mist*.21-.13)*3.);
  vec3 tint=mix(gold,uSecondary,.4);
  col=night*.62+tint*mist*.4*belt+uSecondary*exp(-abs(edge)*13.)*.39;
  if (hit < 1e2) {
    vec3 norm=normalize(uEye+ray*hit);
    vec3 local=transpose(uRing)*norm;
    float day=smoothstep(-.23,.74,dot(norm,starLight));
    float ridges=fbm3(local.xy*vec2(4.,14.)+vec2(time*.05,2.));
    float swirl=local.y+.021*sin(8.*local.x+time*.18)+.035*ridges;
    float stripe=fbm3(vec2(swirl*21.,time*.021));
    float detail=vnoise(vec2(swirl*123.,local.z*1.8));
    vec3 cloud=mix(uPrimary,uSecondary,clamp(.5+.36*sin(swirl*12.)+.19*stripe,0.,1.));
    cloud=mix(cloud,vec3(.85,.87,1.),smoothstep(.44,.94,stripe)*.85);
    float fresnel=pow(1.-clamp(-dot(ray,norm),0.,1.),2.);
    float shadow=1.-.69*smoothstep(.018,.06,local.y)*(1.-smoothstep(.18,.25,local.y))*smoothstep(.12,.44,local.z);
    col=night*.72+cloud*(.32+stripe*.89+detail*.28)*(.055+day*1.15)*shadow;
    col+=mix(uSecondary,vec3(.72,.96,1.),.57)*fresnel*(.24+day*2.25)*energy;
  } else {
    float glow=max(0.,dot(dir,normalize(starLight.xy)));
    col+=mix(uSecondary,sun,.58)*exp(-outside*64.)*(.17+glow*1.36);
  }
  col=annulus(col,ray,hit,sun,uPrimary);
  // A small companion crosses the empty part of the orbit.
  vec2 moon=p-vec2(-.39+.085*cos(time*.105),.215+.043*sin(time*.105));
  float m=length(moon);
  float mr=.036;
  if(m<mr){
    vec3 moonNormal=vec3(moon/mr,sqrt(max(0.,1.-dot(moon,moon)/(mr*mr))));
    col=night*.67+mix(uSecondary,vec3(.9),.47)*max(0.,dot(moonNormal,starLight))*(.4+.5*fbm2(moon*165.));
  }
  col+=tint*.34*exp(-abs(m-mr)*324.);
#else
  if (sea < 0.0) {
    // Dust clouds sweep obliquely behind a backlit planetary limb.
    vec2 sky = vec2(p.x*.77+p.y*.31, p.y-p.x*.25);
    float cloud = fbm3(sky*vec2(3.5,7.0)+vec2(time*.012,41.));
    float mist = bell((sky.y+.035+(cloud-.5)*.32)*3.8);
    float dawn = exp(sea*12.) * (.2+.8*bell(p.x*2.));
    col = night * (.76+cloud) + fire * (.034 + .17*mist*cloud + .34*dawn);
    col += mix(vec3(.08,.13,.25),uSecondary,.28)*cloud*mist*.45;
    float theta = .72 + .34*sin(time*.13);
    vec2 axis = vec2(cos(theta),sin(theta));
    float lit = pow(max(0.,dot(axis,dir)),5.);
    vec2 limb = dir + vec2(-dir.y,dir.x)*outside*.26;
    float plume = fbm3(limb*5.5 + time*.032 + outside*1.7);
    float streak = fbm2(limb*38.0-time*.065+outside*3.0);
    float rays = (.17+.93*plume*plume+.38*streak) * exp(-outside*(6.8-2.5*plume));
    float face = smoothstep(-1.2/uRes.y,1.2/uRes.y,edge);
    float glow = (.25+.75*lit) * energy;
    col += fire * rays * (1.1+lit*.9)*energy;
    col += gold * exp(-outside*20.) * (.30+streak*.75+lit)*energy;
    col += sun * exp(-outside*95.) * (.43+plume+lit*1.9)*energy;
    // Recessed, cool nightside. A thin scattering rim survives against the water.
    vec3 n = hit < 1e2 ? normalize(uEye + ray*hit) : vec3(dir,0.);
    float fresnel = pow(clamp(1.+dot(ray,n),0.,1.),3.);
    float terrain = fbm3(n.xy*vec2(5.,12.)+vec2(time*.007,0.));
    vec3 nightside = night * (.38+terrain*.39) + fire*.018*terrain;
    nightside += (gold*.36+sun*.06) * fresnel * (.3+lit);
    nightside += vec3(.04,.06,.12)*fresnel*(1.-lit);
    col = mix(nightside,col,face);
    col += sun * exp(-abs(edge)*440.) * (.55+1.78*glow+streak);
#ifndef HORIZON
    col = annulus(col,ray,hit,sun,fire);
#endif
    // A sun bead, a short anamorphic streak and optical bloom. No post-process pass.
    vec2 q = p - axis*(radius+.003);
    float point = length(q);
    col += (sun*3.5*exp(-point*64.) + gold*.60*exp(-point*11.))*energy;
    col += sun*(.57*exp(-abs(q.y)*560.-abs(q.x)*8.) + .10*exp(-abs(q.y)*72.-abs(q.x)*4.))*energy;
    float ridge = fbm3(vec2((uv.x+ray.x*.042)*aspect*11.,81.));
    float shore = horizon - .006 - ridge*ridge*.067;
    float silhouette = smoothstep(shore-.0015,shore+.0015,uv.y);
    col = mix(col, night*1.35 + fire*(.08+exp(sea*77.)*.17), silhouette);
  } else {
    // Shortening waves and broken, tapered specular reflections on the night sea.
    float depth = sqrt(sea+.002);
    float angle = p.x/(.35+depth);
    vec2 plane = vec2(angle*5.2+time*.045,depth*97.-time*.65);
    float wave = fbm3(plane);
    float detail = vnoise(plane*vec2(4.,2.1)+vec2(5.,time*.45));
    float ripple = .72*wave+.28*detail;
    float reflected = bell((p.x+(ripple-.48)*(.28+.8*sea))/(.065+depth*.30));
    float glitter = smoothstep(.48,.77,ripple);
    float fog = exp(-sea*19.);
    col = night*(1.2+wave) + fire*(.045+.18*fog+.075*wave);
    col += mix(fire,gold,glitter) * (.13+1.14*glitter+.38*fog)*reflected*energy;
    col += sun*reflected*smoothstep(.61,.78,ripple)*(.68+uMusic.z*.45);
    col += gold*exp(-sea*250.)*(.10+.38*reflected);
  }
#endif
  float vignette = .52+.48*smoothstep(.0,.66,uv.x);
  vignette *= .80+.20*smoothstep(.0,.16,uv.y);
  vignette *= 1.-.46*smoothstep(.78,1.,uv.y);
  col = vec3(1.) - exp(-col * vignette * uExposure * 1.16);
  col = darkenBehindLyrics(col,uv,uDeep);
  col += (hash21(gl_FragCoord.xy)-.5)*.010;
  fragColor = vec4(col,1.);
}
`

const DUST_VERTEX = `#version 300 es
${COMMON}
uniform mat4 uVP;
out vec3 vColor;
void main() {
  float id = float(gl_InstanceID);
  float seed = hash1(id+.347);
  float s = hash1(id*1.73+8.);
  float v = hash1(id*3.87+91.);
#ifdef HORIZON
  bool star = true;
#else
  bool star = (gl_InstanceID % 4 == 0);
#endif
  vec3 pos;
  float size;
  if (star) {
    // The sky is a shell around the orbit, well behind the eclipse.
    pos = (vec3(seed,s,v)*2.-1.) * vec3(36.,19.,9.) - vec3(0.,0.,26.);
    float glint = hash1(id+4.7);
    float shine = (.61+.39*sin(uTime*(.6+v)+id))*(.08+.68*pow(glint,5.));
    vColor = mix(vec3(.68,.81,1.),vec3(1.,.9,.73),v)*shine*(1.+.7*uMusic.z);
    size = 1.35+glint*glint*2.8;
  } else {
    float r = mix(1.24,2.32,s);
    if (v > .55) r = 1.84+(s-.5)*.18;
    float a = seed*6.283185 + uTime*.158/(r*sqrt(r));
    float thickness = (hash1(id+7.29)-.5) * (.016+.38*pow(v,7.));
    pos = uRing*vec3(cos(a)*r,thickness,sin(a)*r);
    float lit = smoothstep(-.5,.8,pos.x+pos.z*.8);
    float scintillation = .70+.30*sin(a*9.+uTime*.68+id);
    vColor = mix(uPrimary,vec3(1.,.96,.88),v) * (.15+.85*lit) * scintillation
      * (.2+1.2*uBalance)*(.4+.8*uMusic.z+.36*uMusic.w);
    size = .64 + 2.65*pow(v,6.);
  }
  vec3 delta = pos-uEye;
  gl_Position = uVP*vec4(pos,1.);
  vec2 screen = gl_Position.xy/gl_Position.w*.5+.5;
  float opacity = smoothstep(1.-uDisc.w,1.07-uDisc.w,screen.y);
  if (uLyricScrim.y > 0.) {
    if (uScrimMode==0) opacity *= .26+.74*smoothstep(uLyricScrim.y-.12,uLyricScrim.y+.22,screen.x);
    if (uScrimMode==1) opacity *= .48;
    if (uScrimMode==2) opacity *= .35+.65*smoothstep(.31,.56,screen.y);
  }
  if (planet(normalize(delta)) < length(delta)) opacity = 0.;
  vColor *= opacity;
  gl_PointSize = max(1.,size*uRes.y/920.);
}
`
const DUST_FRAGMENT = `#version 300 es
precision highp float;
in vec3 vColor;
out vec4 fragColor;
void main() {
  vec2 p = gl_PointCoord*2.-1.;
  fragColor = vec4(vColor * exp(-dot(p,p)*3.),0.);
}
`

export async function createEclipsePass(gl: WebGL2RenderingContext, signal: AbortSignal, subject: 'eclipse' | 'orbit' | 'horizon'): Promise<ScenePass | null> {
  const shader = (s: string) => s.replace('#version 300 es', '#version 300 es\n#define ' + subject.toUpperCase())
  const [sky, dust] = await Promise.all([
    linkSceneProgram(gl, SCENES_VERTEX, shader(ECLIPSE_SKY), signal).catch(() => null),
    linkSceneProgram(gl, shader(DUST_VERTEX), DUST_FRAGMENT, signal).catch(() => null),
  ])
  if (!sky || !dust || signal.aborted) {
    gl.deleteProgram(sky)
    gl.deleteProgram(dust)
    return null
  }

  const camera = new PerspectiveCamera(38, 1, .1, 90)
  const ring = new Object3D()
  const vp = new Matrix4(), inverse = new Matrix4()
  const pose = { distance: 6.7, yaw: -.15, lift: .078, tilt: .31, x: .704, y: .402 }
  // Drive one paused choreography from scene time. No independent camera RAF or wall clock.
  const shot = gsap.timeline({ paused: true, defaults: { ease: 'sine.inOut' } })
    .to(pose, { distance: 6.0, yaw: .16, lift: .122, tilt: .39, x: .69, y: .398, duration: 15 })
    .to(pose, { distance: 7.7, yaw: .29, lift: .038, tilt: .20, x: .729, y: .42, duration: 19 })
    .to(pose, { distance: 6.7, yaw: -.15, lift: .078, tilt: .31, x: .704, y: .402, duration: 22 })

  const uniforms = (program: WebGLProgram) => {
    const loc = (name: string) => gl.getUniformLocation(program, name)
    return {
      program, eye: loc('uEye'), ring: loc('uRing'), primary: loc('uPrimary'), secondary: loc('uSecondary'),
      deep: loc('uDeep'), res: loc('uRes'), disc: loc('uDisc'), time: loc('uTime'), music: loc('uMusic'),
      balance: loc('uBalance'), scrim: loc('uLyricScrim'), mode: loc('uScrimMode'),
    }
  }
  const programs = [uniforms(sky), uniforms(dust)]
  const invLoc = gl.getUniformLocation(sky, 'uInverse'), vpLoc = gl.getUniformLocation(dust, 'uVP')
  const exposure = gl.getUniformLocation(sky, 'uExposure')
  const ringBasis = new Matrix3()
  const focalLength = .5 / Math.tan(camera.fov * Math.PI / 360)
  return {
    draw(phase, colors, scrim, mode, atmosphere, balance, bass, mid, high, beat) {
      const w = gl.drawingBufferWidth, h = gl.drawingBufferHeight
      shot.render(phase % shot.duration(), true)
      const dist = pose.distance * Math.max(1, .91 * h / w) * (subject === 'horizon' ? 1.09 : 1)
      const x = mode === 2 ? .5 : pose.x, y = mode === 2 ? .368 : subject === 'orbit' ? .49 : pose.y
      camera.position.set(Math.sin(pose.yaw)*dist, pose.lift*dist, Math.cos(pose.yaw)*dist)
      camera.lookAt(0, 0, 0)
      camera.setViewOffset(w, h, (.5 - x) * w, (.5 - y) * h, w, h)
      camera.updateMatrixWorld()
      vp.multiplyMatrices(camera.projectionMatrix, camera.matrixWorldInverse)
      inverse.copy(vp).invert()
      const radius = focalLength / Math.sqrt(camera.position.lengthSq() - 1)
      const horizon = subject === 'orbit' ? 1.2 : Math.max(.705, y + radius + .058)
      ring.rotation.set((subject === 'orbit' ? .32 : .17) + bass * .012, 0, subject === 'orbit' ? -pose.tilt : pose.tilt, 'ZXY')
      ring.updateMatrix()
      ringBasis.setFromMatrix4(ring.matrix)
      for (const u of programs) {
        gl.useProgram(u.program)
        gl.uniform2f(u.res, w, h)
        gl.uniform4f(u.disc, x, y, radius, horizon)
        gl.uniform3f(u.eye, camera.position.x, camera.position.y, camera.position.z)
        gl.uniformMatrix3fv(u.ring, false, ringBasis.elements)
        gl.uniform3fv(u.primary, colors.primary)
        gl.uniform3fv(u.secondary, colors.secondary)
        gl.uniform3fv(u.deep, colors.deep)
        gl.uniform3fv(u.scrim, scrim)
        gl.uniform1i(u.mode, mode)
        gl.uniform1f(u.time, phase)
        gl.uniform1f(u.balance, subject === 'orbit' ? .60 : balance)
        gl.uniform4f(u.music, bass, mid, high, beat)
        if (u.program === sky) {
          gl.uniformMatrix4fv(invLoc, false, inverse.elements)
          gl.uniform1f(exposure, atmosphere)
          gl.drawArrays(gl.TRIANGLES, 0, 3)
        } else {
          gl.uniformMatrix4fv(vpLoc, false, vp.elements)
          gl.enable(gl.BLEND)
          gl.blendFunc(gl.ONE, gl.ONE)
          gl.drawArraysInstanced(gl.POINTS, 0, 1, Math.min(subject === 'horizon' ? 3600 : 16000, Math.max(1400, Math.round(w * h / 110))))
          gl.disable(gl.BLEND)
        }
      }
    },
    dispose() {
      shot.kill()
      gl.deleteProgram(sky)
      gl.deleteProgram(dust)
    },
  }
}
