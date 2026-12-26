import { SCENE_LIGHTING } from '../scenes-shader'
import type { StudioArtwork } from '../scenes-palette'
import { vistas } from './vistas'
import { space } from './space'
import { objects } from './objects'

const catalog = { ...vistas, ...space, ...objects } satisfies Record<StudioArtwork, string>

// The poster and the camera view share the art direction and audio clock. Only
// the selected composition is linked. No Three.js or GSAP is needed for 2D.
const paint = `
const float PI=3.14159265, TAU=6.28318531;
float sat(float x){return clamp(x,0.,1.);}
float sq(float x){return x*x;}
float band(float d,float w){return 1.-smoothstep(w,w+max(.0006,fwidth(d)),abs(d));}
float disk(float d,float radius){return 1.-smoothstep(radius,radius+max(.0006,fwidth(d)),d);}
float halo(float d,float decay){return exp(-abs(d)*decay);}
mat2 turn(float a){float s=sin(a),c=cos(a);return mat2(c,s,-s,c);}
vec3 gold(){return mix(vec3(1.6,.79,.24),primary,.23);}
vec3 ice(){return mix(vec3(.34,.81,1.25),secondary,.27);}
float grain(vec2 uv){return hash21(floor(uv*res))-.5;}
float stars(vec2 p,float scale){
  vec2 q=p*scale,id=floor(q);
  float k=hash21(id+.39);
  vec2 f=fract(q)-.17-.66*vec2(hash21(id+.02),hash21(id+5.62));
  float d=dot(f,f);
  float flare=exp(-min(abs(f.x),abs(f.y))*68.-d*21.);
  return smoothstep(.8,1.,k)*(.67+.28*sin(time*1.7+k*313.)+.31*music.z)*
    (exp(-d*(112.+208.*k))+.28*exp(-d*31.)+step(.983,k)*flare);
}
vec3 night(vec2 p){
  float fog=fbm3(p*2.3+time*.013);
  return deep*.57+secondary*(.032+.16*sq(fog))+.78*stars(p,29.)+.37*stars(p+9.,53.);
}
// One unit is the half-height of the focal plane at a camera distance of five.
vec2 plane(vec3 ray,float z){
#ifdef SPATIAL
  return (eye.xy+ray.xy*((z-eye.z)/ray.z)) / (2.071*clamp(res.x/res.y,.68,1.));
#else
  return ray.xy;
#endif
}
vec2 screen(vec2 uv){return (uv-.5)*vec2(res.x/res.y,1.)*2.;}
vec2 center(vec3 ray){return plane(ray,0.);}
vec2 distant(vec3 ray){
#ifdef SPATIAL
  return plane(ray,-5.)*.5;
#else
  return ray.xy*.73;
#endif
}
`

export function spatialArtwork(id: StudioArtwork, sky: string = catalog[id]) {
  return '#define SPATIAL\n' + paint + sky
}

export function flatArtwork(id: StudioArtwork) {
  return `#version 300 es
precision highp float;
uniform vec2 uResolution;
uniform vec3 uPrimary,uSecondary,uDeep,uLyricScrim;
uniform int uScrimMode;
uniform float uTime,uBass,uMid,uHigh,uBeat,uReactivity,uAtmosphere,uChromeFade;
out vec4 fragColor;
#define res uResolution
#define primary uPrimary
#define secondary uSecondary
#define deep uDeep
#define time uTime
vec4 music;
${SCENE_LIGHTING}
${paint}
${catalog[id]}
void main(){
  vec2 uv=gl_FragCoord.xy/res;
  vec2 focus=vec2(uScrimMode==2?.5:.665,uScrimMode==2?.61:.54);
  vec2 p=(uv-focus)*2.*vec2(res.x/res.y,1.)/clamp(res.x/res.y,.68,1.);
  music=clamp(vec4(uBass,uMid,uHigh,uBeat)*uReactivity,0.,1.6);
  vec3 c=shade(vec3(p,-1.),uv);
  float edge=1.-.46*dot(uv-.5,uv-.5);
  float chrome=(1.-smoothstep(.0,.19,uv.y))*.36*uChromeFade+smoothstep(.84,1.,uv.y)*.29;
  float paper=.024*grain(uv);
  c=1.-exp(-max(c,vec3(0.))*edge*(1.-chrome)*uAtmosphere*1.32);
  c=darkenBehindLyrics(c,vec2(uv.x,1.-uv.y),deep);
  fragColor=vec4(c+paper,1.);
}
`
}
