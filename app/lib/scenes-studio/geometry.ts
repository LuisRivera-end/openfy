import type { MeshPart } from '../scenes-3d/pass'

const math = `
const float PI=3.14159265,TAU=6.28318531;
float sat(float x){return clamp(x,0.,1.);}
float sq(float x){return x*x;}
float halo(float x,float k){return exp(-abs(x)*k);}
mat2 turn(float angle){float c=cos(angle),s=sin(angle);return mat2(c,s,-s,c);}
`

// Each patch is sampled by the shared triangle-strip vertex shader. The same
// grid is also used for the lightweight additive light volumes.
export function surface(columns: number, rows: number, count: number, form: string, material: string, additive = false): MeshPart {
  return {
    columns, rows, count, additive,
    vertex: math + form,
    fragment: (additive ? '#define RADIANCE\n' : '') + math + material,
  }
}

export const box = `
vec3 cube(vec2 st,float id){
  vec2 t=st*2.-1.;
  float s=mod(id,2.)*2.-1.,face=mod(floor(id*.5),3.);
  return face<1.?vec3(t,s):face<2.?vec3(s,t):vec3(t.y,s,t.x);
}
`
