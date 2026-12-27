export const objects = {
  'rose-window': `
vec3 glass(vec2 q,float wheel){
  float a=atan(q.y,q.x)+wheel,r=length(q);
  float sector=TAU/12.;
  vec2 s=turn(-sector*floor(a/sector+.5))*turn(wheel)*q;
  s.y=abs(s.y);
  float flower=length((s-vec2(.47,0.))*vec2(.44,1.));
  float petals=length((turn(-sector*.5)*s-vec2(.79,.0))*vec2(.68,1.));
  float core=length((s-vec2(.22,.0))*vec2(.52,1.));
  float vein=min(abs(flower-.119),min(abs(petals-.127),abs(core-.062)));
  float rim=min(abs(r-.956),min(abs(r-.915),min(abs(r-.123),abs(r-.66))));
  float lead=min(vein,rim);
  float pane=step(.119,flower)+2.*step(.127,petals)+3.*step(.062,core)+4.*step(.65,r);
  float k=fract(.211*pane+.3333333*floor(a/sector+.5));
  vec3 pigment=mix(primary,mix(secondary,vec3(.046,.27,1.46),.71),step(.52,k));
  pigment=mix(pigment,vec3(.014,.61,1.35),step(.61,k));
  pigment=mix(pigment,gold(),step(.86,k));
  float detail=pow(.5+.5*cos(12.*a),4.);
  pigment+=ice()*sq(detail)*.27;
  vec3 colour=pigment*(.78+.17*cos(r*71.))+.14*detail;
  colour=mix(colour,deep*.42,band(lead,.006));
  return colour+gold()*.64*band(rim-.009,.003);
}
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=center(ray);
  p*=.81;
  vec3 c=glass(p,time*.054);
  float radius=length(p);
  float a=atan(p.y,p.x);
  float edge=abs(fract((radius-.96)*4.6)-.5);
  c=mix(c,primary*.16+gold()*.61*band(edge,.045)+secondary*.46*step(.26,cos(a*72.+time)),smoothstep(.96,1.,radius));
  c+=gold()*halo(radius,5.)*(1.+music.x*.54);
  return c;
}
`,
  'glass-city': `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=screen(uv);
  float waterline=p.y+.51;
  float ripple=fbm3(vec2(p.x*9.,p.y*85.-time*2.7));
  float x=p.x+(waterline<0.?(ripple-.5)*waterline*.34:0.);
  vec3 tint=mix(primary,vec3(.0,.65,1.32),.54);
  vec3 violet=mix(secondary,vec3(.88,.16,1.),.63);
  vec3 c=deep+.31*tint*halo(waterline-.41,1.24)+.22*violet*sq(ripple)+.66*stars(p,19.);
  float f=x*12.;
  float peak=hash21(vec2(floor(f),.71));
  float h=.19+.96*peak+.14*sin(time*1.7+floor(f))+.22*music.x;
  float bars=max(abs(fract(f)-.5)-.41,abs(waterline)-h);
  vec3 col=mix(tint,violet,.5+.5*sin(f*.19-time*.34+peak));
  c=mix(c,col*(.39+abs(waterline)*.78)*(.62+.38*step(.17,fract(waterline*24.))),1.-smoothstep(-.01,.01,bars));
  c+=gold()*(1.-smoothstep(.009,.014,abs(abs(waterline)-h-.052)))*step(.13,fract(f));
  return c*(waterline<0.?.08+sq(ripple):1.);
}
`,
  jellyfish: `
vec3 jelly(vec2 p,float seed,vec3 tint){
  float t=time*1.27+seed;
  p=turn(.14*sin(t*.53))*p;
  float pulse=sin(t)+.67*music.x;
  p.y+=.14*pulse;
  float x=p.x*(1.+.105*pulse);
  float y=p.y*(1.-.15*pulse);
  float hood=length(vec2(x,y*1.31));
  float rim=y-.081*sin(15.*x+t)+.22*(1.-x*x);
  vec3 c=vec3(0.);
  float tail=sat(-y/3.12);
  const int threads=9;
  for(int i=0;i<threads;i++){
    float k=float(i)/float(threads-1);
    float f=float(i)*6.71+seed;
    float dx=x-(k-.5)*1.39*(1.-.38*tail)+.16*tail*sin(9.*y+f+time*2.3)+.315*tail*cos(3.*y+1.4*t+f);
    float fade=sat(1.+.34*y+.24*sin(f))*smoothstep(-.23,.06,-rim);
    c+=mix(tint,ice(),k)*(.65*halo(dx,53.)+.15*halo(dx,12.))*fade;
  }
  float rib=sin((x/(1.21-y))*13.);
  c+=tint*(.31+.36*step(.6,rib))*step(0.,rim)*disk(hood,1.);
  c+=tint*(.47*halo(hood-1.,13.)+.71*halo(hood-1.,69.))*smoothstep(-.21,.09,rim);
  c+=ice()*.73*halo(rim,22.)*disk(abs(x),1.);
  return c+tint*.21*halo(hood,1.);
}
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=screen(uv);
  vec3 c=deep*.63+ice()*.13*sq(uv.y)+.13*secondary*fbm3(p*1.4+.05*time);
  c+=.39*stars(distant(ray)-vec2(.0,time*.034),15.);
  for(int i=0;i<5;i++){
    float k=float(i);
    vec2 q=center(ray);
    float scale=5.9-k*.91;
    vec2 offset=vec2(-.39*k+.12*sin(time*.29+k*2.),.33+.31*sin(k*4.7+time*.2));
    if(i==4)offset=vec2(.0,.24);
    if(i==1)offset.x=.74;
    c+=jelly((q-offset)*scale,k*6.2,mix(secondary,primary,.14+.21*k))*(.33+.16*k);
  }
  return c;
}
`,
  'lotus-pond': `
vec3 bloom(vec3 base,vec2 p){
  float r=length(p);
  vec3 pink=mix(primary,vec3(1.28,.18,.49),.54);
  vec3 c=base*(1.-.64*halo(r,2.4));
  for(int i=0;i<5;i++){
    float k=float(i);
    float a=atan(p.y,p.x)+k*2.4+.086*time;
    float sector=TAU/(12.-k);
    float ang=mod(a+.5*sector,sector)-.5*sector;
    float size=1.-.167*k+.031*cos(time*.79+k);
    vec2 q=vec2(cos(ang),sin(ang))*r/size;
    float edge=abs(q.y)-(.47*sqrt(max(.0,q.x*(1.-q.x)))*(1.31-q.x));
    float petal=max(q.x-1.,edge);
    vec3 col=mix(pink,vec3(1.73,.88,.84),smoothstep(.24,1.,q.x));
    col*=.62+.34*step(.0,q.y);
    c=mix(c,col,disk(petal,0.));
    c+=.49*gold()*halo(petal,96.)*smoothstep(.3,.91,q.x);
  }
  return mix(c,gold()*1.54+.75*stars(p,25.),disk(r,.139));
}
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=center(ray);
  float wave=fbm3(p*vec2(23.,42.)-.31*time);
  vec3 c=vec3(.018,.077,.12)+ice()*.22*wave+secondary*.14*fbm3(p*4.);
  vec2 pos=p+.07*vec2(sin(.27*time),cos(time*.34));
  vec2 cell=floor(pos*1.23);
  vec2 q=fract(pos*1.23)-.5;
  float rnd=hash21(cell);
  float a=atan(q.y,q.x)+time*.053+41.*rnd;
  float radius=.22+.23*rnd;
  float pad=length(q)-radius;
  float leaf=(1.-smoothstep(-.005,.005,pad))*(1.-smoothstep(.91,.94,sin(a)));
  vec3 green=mix(vec3(.024,.26,.146),ice(),.097);
  green*=.56+.47*rnd+.14*sat(sin(19.*a))+.21*halo(pad,35.);
  c=mix(c,green,leaf);
  float r=length(p)+.01*wave;
  float ring=fract(2.64*r-time*.41);
  c+=ice()*.29*halo(ring-.51,23.)*(1.-leaf);
  c=bloom(c,(p-vec2(-1.34,-.56))*3.);
  return bloom(c,p*(1.48-.051*music.y));
}
`,
  'silk-rose': `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=center(ray);
  vec3 red=mix(primary,vec3(1.1,.018,.12),.59);
  vec3 ink=mix(secondary,vec3(.23,.023,.084),.62);
  vec3 c=deep;
  float a=atan(p.y,p.x)-time*.09;
  float r=length(p);
  float petals=5.*a+9.*log(r+.11);
  float wave=sin(petals)+.28*sin(2.*petals+r*7.+.28*time);
  float silk=.5+.5*cos(petals);
  c+=mix(ink,red,silk)*(.25+.42*silk+.41*halo(wave,3.));
  c+=gold()*.44*halo(wave-.25,26.)*sq(silk);
  c+=primary*.41*band(fract(wave*5.)-.5,.026)*(.7+music.y*.31);
  c*=smoothstep(.0,.34,r);
  return c;
}
`,
} as const
