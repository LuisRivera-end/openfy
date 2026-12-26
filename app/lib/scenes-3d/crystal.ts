// A convex cut is the intersection of its facet half-spaces. Trace inside the
// stone too, so each facet can reflect a different part of the light stage.
export const prism = `
mat2 turn(float a){return mat2(cos(a),sin(a),-sin(a),cos(a));}
vec3 spectral(float f){
  vec3 rgb=.5+.5*cos(6.283185*(f+vec3(0.,-.333,.333)));
  return rgb*rgb;
}
struct Cut {float entry; float exitT; float seam; vec3 front; vec3 back;};
void facet(vec3 p,vec3 v,vec3 n,float w,inout Cut hit){
  float slope=dot(v,n);
  float t=(w-dot(p,n))/(abs(slope)<.00001?.00001:slope);
  if(slope<0.){
    if(t>hit.entry){
      hit.seam=hit.entry;
      hit.entry=t;
      hit.front=n;
    }else hit.seam=max(hit.seam,t);
  }else if(t<hit.exitT){
    hit.exitT=t;
    hit.back=n;
  }
}
Cut crystal(vec3 p,vec3 v){
  Cut h=Cut(-100.,100.,-100.,vec3(0.),vec3(0.));
  for(int j=0;j<8;j++){
    float a=.78539816*float(j);
    vec2 edge=vec2(cos(a),sin(a));
    vec2 cut=turn(.392699)*edge;
    facet(p,v,vec3(edge.x,.29,edge.y),.844,h);
    facet(p,v,vec3(edge.x,-.342,edge.y),.844,h);
    facet(p,v,vec3(cut.x,.81,cut.y),1.128,h);
    facet(p,v,vec3(cut.x,-.73,cut.y),1.08,h);
  }
  return h;
}
vec3 softbox(vec3 r,vec3 p){
  vec3 q=r+.23*p;
  float a=q.y+.45*q.x-.47*q.z;
  float b=q.x-.32*q.z+.13*p.y;
  float white=exp(-abs(a-.52)*17.)+exp(-abs(b+.42)*48.)+exp(-abs(a+.87)*52.);
  vec3 hue=mix(primary,secondary,smoothstep(-.46,.44,q.y));
  white+=.6*exp(-abs(a+.23*b+.08)*96.)+1.42*exp(-abs(b+.23*a-.3)*91.);
  vec3 strip=mix(vec3(.01,.26,1.),vec3(.49,.015,1.),.5+.48*sin(q.x*3.+q.y));
  float band=exp(-abs(b-.52)*7.5)+exp(-abs(a+.19)*9.);
  return hue*(.014+.34*pow(max(.0,r.y),4.))+(strip*1.46+hue*.49)*band+vec3(.72,.89,1.)*white*2.1;
}
vec3 exitLight(vec3 ray,vec3 n,vec3 p){
  vec3 r=refract(ray,-n,1.48);
  vec3 g=refract(ray,-n,1.52);
  vec3 b=refract(ray,-n,1.57);
  // Total internal reflection returns a zero vector. Never light that channel as transmission.
  return vec3(dot(r,r)*softbox(r,p).r,dot(g,g)*softbox(g,p).g,dot(b,b)*softbox(b,p).b);
}
vec3 mainCut(vec3 col,vec3 ray,vec3 origin,float scale,inout float closest){
  vec3 p=(eye-origin)/scale, v=ray;
  vec3 nearest=p-v*dot(p,v);
  if(dot(nearest,nearest)>2.24)return col;
  mat2 tilt=turn(.29+.18*sin(time*.22)),rot=turn(.31+.17*sin(time*.31));
  mat2 spin=turn(.226*time);
  p.xy=tilt*p.xy; v.xy=tilt*v.xy;
  p.yz=rot*p.yz; v.yz=rot*v.yz;
  p.xz=spin*p.xz; v.xz=spin*v.xz;
  Cut h=crystal(p,v);
  if(h.entry>=h.exitT || h.entry<0.)return col;
  closest=h.entry*scale;
  vec3 point=p+h.entry*v;
  vec3 normal=normalize(h.front);
  vec3 r=reflect(v,normal);
  vec3 internal=refract(v,normal,1./1.52);
  Cut mid=crystal(point,internal);
  vec3 rear=point+internal*mid.exitT;
  vec3 n=normalize(mid.back);
  vec3 bounce=reflect(internal,n);
  Cut last=crystal(rear,bounce);
  vec3 endPoint=rear+last.exitT*bounce;
  vec3 lastN=normalize(last.back);
  float grazing=clamp(1.+dot(v,normal),0.,1.);
  float fresnel=.045+.955*pow(grazing,5.);
  float path=mid.exitT+.3*last.exitT;
  float edge=exp(-abs(h.entry-h.seam)*210.)+exp(-abs(h.exitT-h.entry)*28.);
  vec3 exiting=exitLight(internal,n,rear);
  vec3 reflected=exitLight(bounce,lastN,endPoint)+softbox(reflect(bounce,lastN),endPoint)*.48;
  float tir=1.-smoothstep(.65,.81,dot(internal,n));
  vec3 glass=exiting*.75+reflected*(.28+.68*tir);
  glass*=vec3(1.)-min(1.,path*.39)*(1.-mix(primary,vec3(.5,.87,1.),.54))*.76;
  glass=mix(glass,softbox(r,point)*2.4,.16+.82*fresnel);
  vec3 band=spectral(.22*point.x-.39*point.y+.42*bounce.z+time*.026);
  vec3 refraction=softbox(bounce,point);
  glass+=refraction*vec3(.16,.32,.47)*pow(.5+.5*cos(3.*rear.x+4.*endPoint.z),4.);
  float shadow=clamp(.49+.44*dot(normal,vec3(-.82,.56,.14)),.13,.86);
  glass*=.28+shadow;
  glass+=primary*vec3(.1,.24,.4)*smoothstep(-.6,.6,point.y);
  float caustic=abs(.54*rear.x+.39*endPoint.y+.12*sin(time*.53));
  glass+=band*exp(-caustic*13.)*1.66;
  glass+=mix(primary,vec3(.86,.97,1.),.74)*(edge*(2.18+music.z)+.62*grazing*grazing);
  glass+=col*.062+deep*.47;
  float plane=dot(rear,vec3(.84,.41,-.37))+.08*sin(time*.68);
  vec3 laser=mix(primary,vec3(.43,.98,1.),.62);
  glass+=laser*exp(-abs(plane)*12.)*(.46+music.x*.26);
  glass+=mix(band,vec3(1.),.66)*exp(-abs(plane)*130.)*2.41;
  glass+=vec3(.72,.87,1.)*exp(-abs(mid.exitT-last.exitT)*41.)*.36;
  return glass;
}

// Octahedral splinters on an inclined elliptical orbit. An inexpensive
// bounding sphere keeps the plane tests local to the projected fragments.
vec3 shards(vec3 col,vec3 ray,float closest){
  for(int i=0;i<11;i++){
    float k=float(i);
    float seed=hash21(vec2(k,3.6));
    float a=k*2.39996+time*.116;
    float radius=1.34+.99*seed;
    vec3 center=vec3(cos(a)*radius,.78*sin(a)+.36*cos(a)+.38*sin(time*.45+k*1.37),sin(a)*1.21);
    float size=.044+.164*seed*seed;
    vec3 p=eye-center;
    float along=-dot(ray,p);
    vec3 nearP=p+along*ray;
    float dist2=dot(nearP,nearP)/(size*size);
    vec3 color=mix(primary,secondary,seed);
    if(along>closest || dist2>6.)continue;
    col+=color*exp(-dist2*.96)*.47;
    mat2 spin=turn(time*(.25+.32*seed)+k),tilt=turn(.74*sin(time*.41+k)+k);
    vec3 v=ray;
    p.xy=tilt*p.xy; v.xy=tilt*v.xy;
    p.xz=spin*p.xz; v.xz=spin*v.xz;
    Cut h=Cut(-100.,100.,-100.,vec3(0.),vec3(0.));
    for(int j=0;j<4;j++){
      float f=float(j)*1.570796;
      vec2 d=vec2(cos(f),sin(f));
      facet(p,v,vec3(d.x,.62,d.y),size,h);
      facet(p,v,vec3(d.x,-.77,d.y),size,h);
    }
    if(h.entry>=h.exitT || h.entry>closest)continue;
    vec3 contact=(p+v*h.entry)/size;
    vec3 normal=normalize(h.front);
    vec3 exitRay=reflect(refract(v,normal,.66),normalize(h.back));
    float rim=exp(-abs(h.seam-h.entry)/size*6.);
    vec3 sheen=softbox(reflect(v,normal),contact)+softbox(exitRay,contact);
    col=col*.15+sheen*.69+color*.1+vec3(.42,.72,1.)*(rim+.034);
    closest=h.entry;
  }
  return col;
}
vec3 flare(vec2 p){
  float d=length(p);
  vec2 q=abs(turn(.41)*p);
  float star=exp(-min(q.x,q.y)*620.-d*19.);
  return vec3(.9,.97,1.)*(exp(-d*98.)*3.+star*1.53+exp(-d*31.)*.54);
}

vec3 shade(vec3 ray,vec2 uv){
  vec3 origin=vec3(0.,.097*sin(time*.49),0.);
  vec3 center=eye+ray*((eye.z-origin.z)/-ray.z)-origin;
  vec2 q=center.xy*.24;
  float tilt=.19+.12*sin(time*.24);
  vec2 beam=turn(tilt)*q;
  float dist=length(q);
  float span=.026+.36*max(0.,beam.x);
  float band=beam.y/span;
  float fan=exp(-band*band*1.47);
  float axis=abs(beam.y);
  float rhythm=1.+.24*music.x+.24*music.w;
  vec3 ice=mix(primary,vec3(.27,.72,1.),.61);
  vec3 col=deep*.49+ice*.18*exp(-dist*3.6)+secondary*.076*exp(-abs(q.y)*7.);
  vec3 rays=mix(ice,spectral(.43-.47*band),smoothstep(-.03,.23,beam.x));
  float stripe=pow(.5+.5*cos(29.*band+sin(band*16.+time*.36)),7.)*smoothstep(.0,.34,beam.x);
  col+=rays*fan*(.53+stripe*1.04)*rhythm;
  col+=ice*exp(-axis*19.)*.41+vec3(.85,.93,1.)*exp(-axis*540.)*1.7*rhythm;
  vec2 sweep=turn(-.51+.21*sin(time*.34))*q;
  col+=mix(secondary,ice,.67)*exp(-abs(sweep.y)*13.)*.39;
  float rays2=atan(sweep.y,abs(sweep.x)+.05);
  col+=mix(secondary,vec3(.54,.12,1.),.63)*exp(-abs(rays2)*4.)*(.19+.32*pow(.5+.5*sin(rays2*65.),9.))*smoothstep(-.54,.2,q.x);
  col+=ice*exp(-abs(dist-.207)*19.)*.36;
  if(ray.y<-.09){
    vec2 floorP=eye.xz+ray.xz*((-1.58-eye.y)/ray.y);
    // The polished surface has fine grooves along the stage, widening with depth.
    vec2 bed=floorP*vec2(1.6,39.);
    float grain=fbm3(bed);
    float scratch=fbm2(bed*vec2(3.,3.8)+grain*2.);
    floorP.x+=.23*(grain-.5)+.065*scratch;
    floorP.y+=.052*scratch;
    float radius=length(floorP);
    float lobe=atan(floorP.y,floorP.x);
    float shine=pow(.5+.5*cos(lobe*8.+time*.73+radius*.76),6.);
    float ripples=.094*sin(lobe*5.+time*.44)+.14*sin(lobe*3.-time*.56);
    vec3 hue=spectral(lobe*.32+radius*.17+time*.062);
    float rim=abs(radius-.86-ripples);
    float pool=exp(-radius*.73);
    float scratchLight=pow(grain+scratch*.22,3.);
    vec3 sheen=mix(ice,hue,.43)*pool*(.23+shine*.59+exp(-rim*11.)*1.8);
    sheen+=mix(hue,vec3(.75,.91,1.),.53)*exp(-rim*78.)*.62;
    sheen+=mix(ice,vec3(.74,.63,.99),.51)*exp(-abs(floorP.x)*2.4)*smoothstep(-1.3,.42,floorP.y)*1.7;
    float haze=smoothstep(.088,.32,-ray.y);
    col*=1.-.82*haze;
    col+=sheen*rhythm*(.22+1.84*scratchLight)*haze;
  }
  float flecks=skyStars(ray.xy,.49)*.58+skyStars(ray.xy,1.74)*.48;
  col+=flecks*ice*(.48+1.74*exp(-dist*2.2));
  float closest=1e3;
  col=mainCut(col,ray,origin,.94+.012*music.x,closest);
  col=shards(col,ray,closest);
  col+=flare(beam-vec2(-.184,0.))*rhythm;
  col+=flare(beam-vec2(.177,0.))*(.62+.37*sin(time*1.62));
  return col;
}
`
