export const space = {
  'pulse-tunnel': `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=center(ray);
  vec3 c=deep*.37;
#ifdef SPATIAL
  // Cross-sections at regular world intervals, with a curved vanishing axis.
  for(int i=0;i<19;i++){
    float z=mod(float(i)*1.28-time*1.35,24.32);
    float depth=3.1-z;
    vec2 q=turn(z*.14+time*.12)*plane(ray,depth);
    q+=.48*vec2(sin(z*.22+time*.29),cos(z*.19+.19*time));
    float a=atan(q.y,q.x);
    float r=length(q)*cos(mod(a+PI/6.,PI/3.)-PI/6.);
    float d=abs(r-1.11-.075*sin(z+time*1.52));
    vec3 neon=mix(primary,secondary,.5+.5*cos(z*.57+time));
    float lit=.68+.46*sin(z*.96+time*1.1)+music.w*.38;
    float tick=step(.36,fract(a*11.459+.31));
    c+=neon*lit*smoothstep(.0,1.,z)*(1.-smoothstep(16.,24.32,z))*
      (1.36*halo(d,98.)+.32*halo(d,13.)+.19*halo(d,3.)+.78*tick*halo(d-.067,229.));
  }
  c+=.38*stars(distant(ray),13.);
  c+=ice()*.37*stars(plane(ray,1.73)+vec2(.05*time,.0),18.);
#else
  p=turn(.085*time)*p;
  float d=length(p),a=atan(p.y,p.x);
  float beat=sin(5.*d-1.74*time+sin(4.*a));
  float wave=d+.056*beat+.07*sin(a*5.+.93*time)*d;
  float f=wave*11.-time*.58;
  float rings=abs(fract(f)-.5);
  float sweep=.69+.25*cos(a*7.-floor(f)*.26+time*.8);
  vec3 ink=mix(primary,secondary,.5+.5*sin(6.*wave-time));
  c+=ink*(.23+.18*beat+1.8*halo(rings,13.)+.63*band(rings,.03))*
    sweep*smoothstep(.0,.24,d)*(1.+music.x*.41);
  c+=ice()*.63*band(rings,.024)*step(.76,fract(a*7.63944+.06*time));
#endif
  return c;
}
`,
  'tidal-map': `
float islands(vec2 p){
  return fbm4(p*1.34+.16*vec2(cos(.21*time),sin(.17*time)))+.13*cos(p.x*3.+p.y*2.+time*.18);
}
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=screen(uv);
  vec3 teal=mix(primary,vec3(.012,.74,.51),.58);
#ifdef SPATIAL
  // Front-to-back relief slices. The overlap between levels forms the cliff faces.
  vec3 c=deep+secondary*.071;
  for(int i=0;i<15;i++){
    float k=float(i)/14.;
    vec2 q=plane(ray,-1.25+2.5*k);
    q.y=(q.y-.48*k+.25)*1.72;
    float h=islands(turn(.37)*q+vec2(time*.034,0.));
    float d=h-.29-k*.59;
    float edge=halo(d,97.);
    vec3 level=mix(secondary*.17,teal*.89,smoothstep(.12,.77,k))*(.56+.44*k);
    level+=mix(ice(),gold(),k)*(.65+.35*music.y)*edge;
    level+=gold()*.45*pow(k,4.);
    c=mix(c,level,smoothstep(-.009,.002,d));
  }
  c+=.064*ice()*fbm2(p*vec2(42.,148.)+time*.33);
  c+=gold()*.56*stars(plane(ray,2.7)+vec2(time*.034,.0),6.4);
#else
  p+=.08*vec2(cos(time*.3),sin(time*.34));
  float n=islands(p);
  float h=n*19.+.17*time;
  float d=abs(fract(h)-.5);
  vec3 ink=mix(secondary,teal,smoothstep(.23,.52,n));
  ink=mix(ink,gold(),smoothstep(.51,.81,n));
  float bold=step(3.,mod(floor(h),4.));
  vec3 c=deep+ink*(.07+.28*sq(n)+(.71+.31*bold)*band(d,.024+.029*bold));
  vec2 lattice=abs(fract(p*4.)-.5);
  c+=.16*ice()*band(min(lattice.x,lattice.y),.001);
  c+=gold()*.62*band(min(lattice.x,lattice.y),.009)*disk(max(lattice.x,lattice.y),.062);
#endif
  return c;
}
`,
  'spiral-galaxy': `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=center(ray);
  vec3 c=night(distant(ray))*.84;
  vec3 hot=mix(vec3(1.46,.62,.18),primary,.19);
  float r=length(p);
  float a=atan(p.y,p.x)-time*.091+3.6*log(.18+r);
  float line=.5+.5*sin(a*3.+.72*sin(3.*a+.84*r));
  float fog=fbm3(turn(-.09*time)*p*13.);
  float filaments=pow(.5+.5*sin(18.*a+13.*fog),3.);
  float density=(.21+line*.86)*(.28+.67*fog+.59*filaments);
  vec3 ink=mix(hot,primary,smoothstep(.0,.6,r));
  c+=mix(ink,secondary,filaments*.78)*density*exp(-r*1.24)*1.64;
  c+=stars(turn(-.085*time)*p,39.)*line*1.64+gold()*halo(r,6.1)*(1.45+.58*music.x);
  return c;
}
`,
  pulsar: `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=turn(.52+.17*sin(time*.38))*center(ray);
  vec3 c=night(distant(ray));
  float r=length(p),jet=abs(p.x)/(.038+abs(p.y)*.19);
  vec3 gas=mix(secondary,vec3(.49,.084,.91),.38);
  float polar=atan(p.y,p.x);
  float field=r/(.19+sq(cos(polar)))-.07*time;
  float d=abs(fract(field*5.)-.5);
  c+=gas*1.38*band(d,.018)*(1.-smoothstep(.5,1.04,r));
  c+=primary*halo(jet,1.8)+ice()*band(jet,.065);
  c+=ice()*.92*band(r-.21,.006);
  c+=primary*.85*halo(r-.125,8.)+vec3(1.13,1.67,2.13)*disk(r,.117+.019*music.w);
  return c+ice()*halo(r,8.);
}
`,
  'binary-suns': `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=center(ray);
  vec3 cold=mix(vec3(.106,.51,1.64),secondary,.16);
  vec3 warm=mix(vec3(1.72,.24,.035),primary,.27);
  vec3 c=night(distant(ray));
  vec2 axis=vec2(cos(.24+time*.121),sin(.24+time*.121));
#ifdef SPATIAL
  axis=vec2(cos(time*.18),.63*sin(time*.18));
  vec2 a=plane(ray,.84*sin(time*.18))+.49*axis;
  vec2 b=plane(ray,-.84*sin(time*.18))-.45*axis;
  c+=.22*primary*fbm3(distant(ray)*3.3+time*.033);
#else
  axis=turn(-.39)*axis;
  vec2 a=p+.46*axis,b=p-.48*axis;
  c+=gold()*.4*band(length(p)-.46,.002);
#endif
  vec2 path=vec2(dot(p,normalize(axis)),dot(p,normalize(vec2(-axis.y,axis.x))));
  float v=sat(.5+path.x/max(.2,.94*length(axis)));
  for(int i=0;i<6;i++){
    float f=float(i);
    float jet=sin(v*PI)*(.24*cos(2.2*f+time*.61)+.035*sin(v*18.+time*2.+f));
    c+=mix(warm,cold,v)*sin(v*PI)*(.24*halo(path.y-jet,76.)+.091*halo(path.y-jet,9.));
  }
  for(int i=0;i<2;i++){
    vec2 d=i==0?a:b;
    float radius=i==0?.297:.224;
    vec3 tint=i==0?warm:cold;
    float r=length(d)/radius;
    float angle=atan(d.y,d.x);
#ifdef SPATIAL
    vec3 normal=vec3(d/radius,sqrt(max(.0,1.-r*r)));
    vec2 plasma=vec2(atan(normal.x,normal.z+.0001)+time*.22,asin(clamp(normal.y,-1.,1.)));
    float heat=fbm4(plasma*4.6+fbm3(plasma*7.+.34*time));
    float flame=fbm3(9.*vec2(cos(angle),sin(angle))+vec2(-r*4.+time,r+time*.21));
    vec3 ball=tint*(.31+2.1*sq(heat)+.65*normal.z)+.46*pow(heat,3.);
    c+=tint*(.56+sq(flame)*2.)*halo(r-1.,3.4+flame*7.);
    c+=tint*halo(r-1.16-.24*(flame-.5),18.)*flame;
#else
    vec3 ball=tint*(1.4-.66*floor((d.y/radius+1.)*5.)*.1);
    c+=tint*(.38*band(r-1.3,.008)+.43*band(r-1.16,.013));
    c+=tint*.72*halo(r-1.,2.)*pow(.5+.5*cos(48.*angle+time),4.);
#endif
    c=mix(c,ball,disk(r,1.));
    c+=(tint+.47)*halo(r-1.,25.)*(1.+music.x*.46)+.41*tint*halo(r-1.,2.);
  }
  return c;
}
`,
  'space-station': `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=center(ray);
  vec3 azul=mix(secondary,vec3(.028,.26,.97),.72);
  vec3 c=night(distant(ray));
  float r=length(p);
  float a=atan(p.y,p.x)+time*.14;
  c+=azul*halo(r-.58,5.);
  for(int i=0;i<5;i++){
    float k=float(i);
    float circle=.13+k*.14;
    float tick=fract((a+time*(.076*k-.134))*3.81972);
    c+=mix(primary,ice(),k*.21)*(.41*band(r-circle,.003)+step(.09+.12*k,tick)*band(r-circle-.028,.013));
  }
  c+=primary*band(abs(sin(3.*a))*r,.016)*disk(r,.678);
  c+=gold()*band(r-.786,.013)*step(.71,fract(a*22.9183));
  c+=ice()*halo(r,11.);
  return c;
}
`,
} as const
