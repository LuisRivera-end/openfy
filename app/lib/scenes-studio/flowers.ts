import { surface } from './geometry'

// The bud wraps around the center, while successive petals bend back and
// roll over at the lip. Evaluate both axes before tilting the whole bloom.
export const rose = surface(50, 22, 32, `
vec3 form(vec2 t,float id){
  float u=t.x*2.-1.,v=t.y;
  float k=(id+.74)/32.,f=hash21(vec2(id,2.7));
  float lip=.89+.11*sin(.61*time+3.*k+id)+.04*music.x;
  float angle=2.399963*id+.055*time+(1.66-.89*k)*u+.105*sin(2.*u+id)+.31*(1.-v);
  float rim=pow(max(v,.0),6.);
  float s=.032+1.5*pow(k,1.14);
  float radius=s*(.39+.52*v+.19*rim*lip-.15*sq(u))+.19*u*sqrt(k)*v;
  radius+=s*rim*(.047*sin(6.*u+id)+.039*cos(9.*u+id*.7));
  radius*=1.+.048*(f-.5);
  radius+=.028*rim*exp(-sq(6.*u))*sin(4.2*id);
  float z=-.74+v*(1.58-.91*k-.63*sq(u)+.076*u);
  z-=.188*k*rim*(1.+.51*cos(6.*u+id));
  z+=.028*rim*sin(12.*u+id)+.081*v*sin(3.*u+.5*id)-.041*rim*exp(-sq(7.*u));
  z+=.043*lip*v;
  z-=.74*v*pow(abs(u),6.);
  radius*=1.-.19*pow(abs(u),8.);
  vec3 p=vec3(radius*vec2(cos(angle),sin(angle)),z);
  p.yz=turn(.19+.11*sin(.19*time))*p.yz;
  p.xz=turn(-.17+.13*cos(.23*time))*p.xz;
  return p+vec3(.0,-.249,-.063);
}
`, `
vec3 finishModel(vec3 p,vec3 n,vec3 view,vec2 t,float id){
  float u=t.x*2.-1.,v=t.y;
  vec3 key=normalize(vec3(-.61,.75,.83)),back=normalize(vec3(.86,.35,.17));
  float soft=sat(.29+.71*dot(n,key));
  float silk=pow(sat(dot(n,normalize(key+view))),15.);
  float rim=pow(1.-sat(dot(n,view)),3.);
  float fold=pow(sat(dot(n,normalize(back+view))),23.);
  float grain=fbm2(vec2(193.*u+3.*sin(v*4.+u),v*13.));
  float velvet=.68+.38*grain+.043*cos(148.*u+v*7.);
  float curl=halo(1.-v,72.)*(.46+.69*soft);
  float occlusion=(.062+.94*pow(v,4.3))*(.46+.54*(1.-sq(u)));
  vec3 ruby=mix(vec3(.79,.007,.043),primary,.11);
  vec3 scarlet=vec3(1.62,.091,.162);
  vec3 c=mix(ruby*.22,scarlet,soft)*velvet;
  c+=vec3(1.39,.56,.46)*(silk+.42*rim)*velvet+vec3(1.,.27,.092)*fold*.82;
  c+=vec3(1.23,.51,.31)*curl*(.57+.52*grain);
  return vec3(.019,.001,.008)+occlusion*c;
}
`)

const pond = `
vec3 onWater(vec3 p){
  p.xz=turn(.28*sin(.17*time))*p.xz;
  p.yz=turn(.69+.07*cos(.14*time))*p.yz;
  return .912*p+vec3(.0,-.405+.039*sin(.94*time),0.);
}
`
const petals = surface(18, 18, 30, pond + `
vec3 form(vec2 t,float id){
  float u=t.x*2.-1.,v=t.y;
  float k=id<12.?.0:id<22.?.5:1.;
  float a=TAU*id/(12.-k*4.)+k*1.71;
  float theta=.115+.83*k+.091*sin(id*316.)+.079*cos(time*.71+.4*id)+music.y*.044;
  float len=1.72-.69*k;
  float w=pow(max(.0,sin(PI*v)),.74)*(.44-.184*k);
  float r=.105+v*len*cos(theta)+.24*v*v-.092*u*u*w;
  float h=.034*k+v*len*sin(theta)+.263*v*v+.41*w*sq(u)+.055*sin(v*PI);
  vec3 p=vec3(r,h,u*w);
  p.xz=turn(a)*p.xz;
  return onWater(p);
}
`, `
vec3 finishModel(vec3 p,vec3 n,vec3 view,vec2 t,float id){
  float u=abs(2.*t.x-1.),v=t.y;
  vec3 key=normalize(vec3(-.66,.94,-.24));
  float back=abs(dot(n,key));
  float edge=pow(u,8.)+pow(v,9.);
  float light=sat(.59+.46*n.y-.22*n.x);
  float vein=.75+.15*cos(26.*u+.31*sin(8.*v))+.1*cos(147.*u);
  vec3 pink=mix(vec3(1.45,.13,.36),primary,.14);
  vec3 c=mix(vec3(1.68,1.04,.73),pink,smoothstep(.19,.93,v));
  c*=.54+.63*light+.33*back;
  c+=vec3(1.34,.58,.31)*(.47*edge+.21*vein+.53*pow(back,9.));
  c+=vec3(.45,.061,.083)*halo(u,31.);
  return c*(.195+.805*smoothstep(.0,.78,v))*(.72+.31*vein);
}
`)

const stamens = surface(7, 8, 79, pond + `
vec3 form(vec2 t,float id){
  float root=sqrt((id+.5)/79.);
  float a=id*2.39996;
  float height=.62+.14*hash21(vec2(id,3.))-.16*root;
  float thick=.011+.026*exp(-sq((t.y-.88)*11.));
  vec3 p=vec3((.11+.167*t.y)*root,height*t.y,.0);
  p.xz+=thick*vec2(cos(TAU*t.x),sin(TAU*t.x));
  p.xz=turn(a)*p.xz;
  return onWater(p);
}
`, `
vec3 finishModel(vec3 p,vec3 n,vec3 view,vec2 t,float id){
  return mix(vec3(.86,.19,.024),vec3(2.46,1.23,.19),t.y)*(.74+.43*n.z-.24*n.x);
}
`)
export const lotus = [petals, stamens]
