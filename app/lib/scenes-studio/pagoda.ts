import { surface } from './geometry'

// A pitched four-sided roof with lifted eaves above each gallery. The lower
// gallery sinks into the pine-covered promontory at the same depth.
export const pagoda = surface(32, 10, 13, `
vec3 form(vec2 t,float id){
  float k=floor(id/3.);
  float part=mod(id,3.);
  float a=TAU*t.x;
  vec2 dir=vec2(cos(a),sin(a));
  float corner=1./max(abs(dir.x),abs(dir.y));
  float size=1.-k*.134;
  float v=t.y;
  float r=.091*size;
  float h=-.176+.111*k;
  if(part<1.){
    h+=v*.128;
  }else if(part<2.){
    r*=1.3;
    h+=.028+v*.018;
  }else{
    r=size*(.024+.126*v);
    h+=.095+size*(.086*sq(1.-v)+.078*(corner-1.)*v*v+.024*pow(v,7.));
  }
  if(id==12.){
    r=.006+.016*sq(sin(v*17.))*(1.-v);
    h=.28+.118*v;
  }
  dir=turn(.27)*dir;
  vec3 p=vec3(.51+r*corner*dir.x,h,r*corner*dir.y)*2.071;
  p.z+=1.25/clamp(res.x/res.y,.62,1.);
  return p;
}
`, `
vec3 finishModel(vec3 p,vec3 n,vec3 view,vec2 t,float id){
  float j=mod(id,3.),v=t.y;
  float light=sat(.21+.73*dot(n,normalize(vec3(-.88,.69,.14))));
  vec3 brass=vec3(.94,.47,.082),wood=vec3(.18,.058,.016);
  if(id==12.)return brass*(.31+light);
  if(j<1.){
    float window=step(.27,fract(t.x*28.))*step(.42,v)*step(v,.76);
    float slat=step(.21,fract(t.x*84.))*step(.15,fract(v*13.));
    return wood*(.24+light)+window*brass*(.59+.74*slat);
  }
  if(j<2.)return wood*(.41+.62*light)+brass*.44*halo(v-.92,13.);
  float line=abs(fract(t.x*76.)-.5);
  vec3 glaze=vec3(.018,.103,.096)*(1.+.73*halo(line,6.));
  return glaze*(.38+light)+brass*(.16+.65*light)*halo(v-.96,24.);
}
`)
