import { surface } from './geometry'

// The cliff in skies.ts uses the same base point, in half-height units.
// Model the masonry, gallery, parapets, roof and lantern frame separately.
const anchor = `
vec3 atCape(vec3 p){
  return (vec3(.22,-.33,0.)+p)*2.071;
}
`
const structure = surface(36, 12, 33, anchor + `
vec3 form(vec2 t,float id){
  float a=t.x*TAU,v=t.y;
  float y=mix(.025,.639,v),r=.109-.082*y;
  if(id==1.){y=.025+.053*v;r=.133-.029*v;}
  if(id==2.){y=.586+.047*v;r=.061+.049*smoothstep(.01,.84,v);}
  if(id==3.){y=.628+.012*v;r=.119-.057*step(.41,v)*v;}
  if(id==4.){y=.636+.152*v;r=.064;}
  if(id==5.){y=.785+.093*v;r=.094*(1.-v);}
  if(id==6.){y=.779+.017*v;r=.096;}
  if(id==7.){y=.844+.091*v;r=.004;}
  if(id==8.){y=.693+.006*v;r=.116;}
  if(id>=9.){
    float angle=TAU*id/12.;
    float radius=id<21.?.114:.066;
    y=.632+(id<21.?.063:.156)*v;
    return atCape(vec3(radius*cos(angle)+.0025*cos(a),y,radius*sin(angle)+.0025*sin(a)));
  }
  return atCape(vec3(r*cos(a),y,r*sin(a)));
}
`, `
vec3 finishModel(vec3 p,vec3 n,vec3 view,vec2 t,float id){
  float side=sat(.19+.58*dot(n,normalize(vec3(-.92,.38,.41))));
  float spec=pow(sat(dot(n,normalize(view+vec3(-.97,.26,.64)))),32.);
  float rim=pow(1.-sat(dot(n,view)),3.);
  vec3 shine=vec3(.49,.72,1.18);
  vec3 amber=vec3(1.87,.94,.26);
  if(id==.0){
    float y=t.y,u=t.x;
    float noise=fbm3(vec2(u*94.,y*49.));
    float joints=step(.92,fract(57.*y))+.38*step(.94,fract(27.*u+.5*floor(y*57.)));
    float course=fract(y*4.3);
    float x=abs(fract((u+.25)*5.+.15)-.5);
    float door=max(x-.063,abs(course-.51)-.113);
    vec3 brick=mix(vec3(.82,.81,.76),vec3(.59,.039,.026),step(.46,fract(2.13*y+.18)));
    vec3 col=brick*(vec3(.043,.087,.19)+shine*side)*(.73+.39*noise-.12*joints);
    col+=shine*(.41*rim+.07*spec)+amber*.24*halo(y-.94,17.);
    if(door<.026)col=deep*.41;
    if(door<.0)col=amber*(.71+.26*cos(y*641.));
    return col;
  }
  if(id==4.){
    float lens=cos(5.*TAU*t.x-time*2.2);
    return amber*(.54+.39*sq(lens)+1.74*halo(t.y-.54,6.))+shine*.21;
  }
  vec3 metal=id==5.?vec3(.36,.054,.026):vec3(.042,.081,.156);
  vec3 c=metal*(.33+.88*side)+shine*(.36*spec+.096*rim);
  c+=amber*(id>=21.?.19:.037)*sat(n.z);
  return c;
}
`)
const beacon = surface(1, 1, 1, anchor + `
vec3 form(vec2 t,float id){
  return atCape(vec3(t-.5+vec2(.0,.717),.074));
}
`, `
vec3 finishModel(vec3 p,vec3 n,vec3 view,vec2 t,float id){
  vec2 q=t-.5;
  float d=length(q);
  float flare=.68+.48*pow(sat(sin(.44*time+.65)),7.);
  vec3 c=vec3(1.2,.62,.21)*flare*(.82*halo(d,11.)+.28*halo(q.y,126.)*halo(q.x,3.));
  return c*(1.-smoothstep(.26,.499,d));
}
`, true)
export const lighthouse = [structure, beacon]
