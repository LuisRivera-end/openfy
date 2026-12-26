import { surface } from './geometry'

// Flame and paper share one path. The light falls to zero before the edge
// of the quad, independently of the distance between neighboring lanterns.
const flight = `
vec3 drift(vec3 p,float id){
  float seed=hash21(vec2(id,.36)),phase=id*2.399;
  float z=1.62-9.6*seed;
  float y=(fract(.093+id*.618+(.027+.014*seed)*time)-.5)*(6.1-z*.91);
  float x=(hash21(vec2(id,.91))-.5)*(8.6-1.62*z)-.57+.29*sin(time*.72+phase);
  float scale=.067+.097*hash21(vec2(id,8.73));
  if(id<3.){
    float h=id<1.?.0:id<2.?1.:-1.;
    y=.21+.53*sin(.39*time+3.4*h)-.64*h;
    x=.29+2.09*h+.36*sin(time*.32+phase);
    z=.91+.42*h+.26*sin(time*.37+id);
    scale=.34-.084*abs(h);
  }
  p.xy=turn(.097*sin(phase+1.2*time))*p.xy;
  return p*scale+vec3(x,y,z);
}
`
const paper = surface(20, 11, 94, flight + `
vec3 form(vec2 t,float id){
  float a=TAU*t.x+.34*time+id,y=t.y;
  float r=.48+.214*y+.108*sin(PI*y)-.098*pow(abs(y*2.-1.),8.);
  return drift(vec3(r*cos(a),2.*y-1.,r*sin(a)),id);
}
`, `
vec3 finishModel(vec3 p,vec3 n,vec3 view,vec2 t,float id){
  float u=t.x,v=t.y;
  float d=dot(n,view);
  float fire=(.73+.12*sin(8.*time+id)+.17*music.w)*halo(v-.19,5.)*pow(d,2.);
  float paper=.58+.22*fbm2(t*vec2(166.,54.))+.32*d;
  float rib=halo(sin(TAU*5.*u),8.)*.29+.14*halo(sin(v*PI*9.),9.);
  vec3 amber=mix(vec3(1.51,.47,.035),vec3(.71,.027,.014),v);
  amber=mix(amber,primary,.09)*paper*(1.-rib)+vec3(3.51,1.79,.49)*fire;
  amber+=vec3(.86,.49,.092)*halo(sin(v*PI*3.),32.);
  if(v<.069||v>.934)amber=vec3(.28,.051,.019)+.38*amber;
  return amber;
}
`)
const glow = surface(1, 1, 94, flight + `
vec3 form(vec2 t,float id){
  return drift(vec3((t-.5)*8.-vec2(0.,.34),0.),id);
}
`, `
vec3 finishModel(vec3 p,vec3 n,vec3 view,vec2 t,float id){
  float d=length(t-.5)*2.;
  float light=exp(-d*d*11.)*(1.-smoothstep(.6,.98,d));
  return vec3(1.13,.46,.096)*light*(.52+.12*music.y+.061*sin(time*7.1+id));
}
`, true)
export const lanterns = [paper, glow]

const current = `
float breathe(float id){return sin(time*2.01+id*5.91);}
vec3 drift(vec3 p,float id){
  float h=breathe(id);
  float scale=id<.5?1.:.21+.46*hash21(vec2(id,3.));
  float x=id<.5?.12:mod(id,2.)<.5?1.45+.21*id:-1.46-.24*id;
  float z=id<.5?-.46:-1.43-4.72*hash21(vec2(id,.147));
  p.xy=turn(.23*sin(id*1.7+time*.71)-.17)*p.xy;
  return p*scale+vec3(x+.24*sin(.37*time+id),.12+.12*h+(id<.5?.27:.92)*sin(id*7.31+time*.38),z);
}
`
const bell = surface(96, 25, 8, current + `
vec3 form(vec2 t,float id){
  float a=TAU*t.x,b=t.y*1.83;
  float edge=pow(t.y,6.);
  float r=sin(b)*(.96+.079*breathe(id)+.021*cos(12.*a)-.08*edge);
  float h=.81*cos(b)+edge*.059*sin(12.*a+.64*time);
  return drift(vec3(r*cos(a),h,r*sin(a)),id);
}
`, `
vec3 finishModel(vec3 p,vec3 n,vec3 view,vec2 t,float id){
  float u=t.x*TAU,v=t.y;
  float a=u+.029*sin(7.*v+time);
  vec3 water=mix(vec3(.075,.71,1.2),secondary,.27);
  vec3 lilac=mix(vec3(1.29,.12,.64),primary,.19);
  float vein=halo(sin(6.*a),13.)+.28*halo(sin(18.*a+v),8.);
  float fringe=pow(1.-sat(dot(n,view)),2.7);
  float d=length(fract(t*vec2(49.,18.))-.5);
  float dots=halo(d,9.)*smoothstep(.4,.96,v);
  float lines=halo(v-.96,68.)+.24*halo(v-.913,143.);
  float organ=halo(v-.52+.09*cos(4.*a+time*.61),18.);
  vec3 c=mix(water,lilac,.5+.49*sin(4.*a+time*.73));
  c*=.059+vein*.34+.71*fringe+.34*organ+.82*dots;
  c+=vec3(.6,.81,1.)*(.47*lines+.82*dots+.11*vein);
  return c*(.91+.26*music.y);
}
`, true)
const trailing = surface(4, 44, 8*30, current + `
vec3 form(vec2 t,float id){
  float m=floor(id/30.),j=mod(id,30.);
  float v=t.y,u=2.*t.x-1.;
  float a=j<6.?TAU*j/6.:TAU*(j-6.)/24.;
  bool lace=j<6.;
  float phase=time*2.18+id*31.;
  float len=lace?1.45:1.49+.92*hash21(vec2(id,2.1));
  float r=lace?.29:.84+.074*breathe(m);
  float bend=phase*.83-v*6.;
  float wave=sin(31.*v+phase);
  float width=lace?(.13+.072*wave):.011;
  vec3 p=vec3(r*cos(a),-.14-.064*cos(12.*a)-len*v,r*sin(a));
  p.xz+=vec2(.24*sin(time*1.32-5.*v+m)+.077*cos(bend),.17*cos(time-6.7*v))*v;
  p.xz+=vec2(cos(a),sin(a))*v*(.031*sin(15.*v+phase)-.33);
  p.x+=u*width*(1.-.81*v);
  if(lace)p.z+=.143*sin(v*23.+phase+u*2.);
  return drift(p,m);
}
`, `
vec3 finishModel(vec3 p,vec3 n,vec3 view,vec2 t,float id){
  bool lace=mod(id,30.)<6.;
  float line=abs(t.x*2.-1.);
  vec3 c=mix(vec3(.071,.76,1.),vec3(1.11,.16,.43),.52+.48*cos(id*2.39));
  float k=lace?.092+.41*pow(line,6.)+.17*pow(1.-dot(view,n),3.):.63*(1.-line);
  return c*k*pow(1.-t.y,1.14);
}
`, true)
export const jellyfish = [bell, trailing]
