// Landscapes use a common horizon in the poster. In the camera view each
// ridge, cloud bank or curtain intersects its own plane along the viewing ray.
export const vistas = {
  'polar-crown': `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=center(ray);
  vec3 c=night(distant(ray))*.74;
#ifdef SPATIAL
  // Look upward along the luminous rim. Each sheet projects farther from the axis.
  for(int i=0;i<5;i++){
    float k=float(i);
    vec2 q=plane(ray,1.45-k*1.45)*(.93-.07*k);
    float a=atan(q.y,q.x)+.09*time-.24*k;
    float r=length(q);
    vec2 arc=vec2(cos(a),sin(a));
    float ridge=.44+.12*k+.12*sin(a*3.+.47*time)+.09*sin(5.*a+time*.23)+.12*fbm3(arc*4.+k+.13*time);
    float d=r-ridge;
    float fold=fbm3(arc*19.+vec2(time*.48,k));
    float streak=vnoise(arc*161.+k+time*.72);
    float w=(.22+.8*fold+.34*streak)*(.55+.54*music.y);
    vec3 tint=mix(primary*vec3(.49,1.38,1.),mix(secondary,vec3(.51,.13,1.),.65),smoothstep(-.35,.19,-d+.1*k));
    c+=tint*w*(.38*exp(-abs(d)*3.2)+halo(d,26.)*.58+.56*halo(d,6.)*step(d,0.));
    c+=vec3(.65,1.,.84)*halo(d,109.)*w*.41;
  }
  c+=ice()*.38*stars(plane(ray,2.),8.);
  c+=vec3(.39,1.15,.78)*.26*stars(plane(ray,.6)-vec2(.0,.018*time),21.);
#else
  p=turn(.19)*p;
  for(int i=0;i<7;i++){
    float k=float(i);
    float y=p.y-(.71-.22*k+.21*sin(p.x*2.3+.31*k+time*.24)+.16*cos(3.9*p.x+.17*time-.43*k));
    float f=fbm2(vec2(p.x*48.+time*.39,k));
    vec3 ink=mix(secondary,primary,.5+.49*sin(k*.85+.9*p.x));
    c+=ink*(.24+.55*f)*halo(y,6.)*(.9+music.y*.38);
    c+=mix(ink,vec3(.87,1.,.89),.46)*(.35*halo(y,46.)+.21*band(y,.003));
  }
#endif
  return c;
}
`,
  'sky-lanterns': `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=screen(uv);
  vec2 sky=distant(ray);
  vec3 c=night(sky)*.57+vec3(.01,.05,.12);
  float ribbon=.22+.21*sin(sky.x*2.4+time*.24)+.12*sin(sky.x*4.-time*.28);
  float a=sky.y-ribbon;
  c+=mix(secondary,vec3(.03,.91,.71),.81)*(.27+fbm2(vec2(sky.x*42.+time*.49,a*.3)))*halo(a,3.5)*(.48+.42*smoothstep(-.12,.13,a));
  c+=gold()*.21*halo(p.y+.69,2.8);
  float lunar=length(p-vec2(.58,.35));
  c=mix(c,vec3(1.3,.47,.13),disk(lunar,.39)*.71);
  c+=gold()*.6*band(lunar-.419,.003);
  for(int i=0;i<3;i++){
    float k=float(i);
    vec2 q=plane(ray,-3.+k*1.4);
    float h=-.42-.2*k+.41*(fbm3(vec2(q.x*2.4,k*16.))-.42);
    c=mix(c,vec3(.067,.12,.21)*(.88-.36*k),disk(p.y,h));
  }
  const int count=3;
  for(int i=0;i<count;i++){
    float k=float(i);
    vec2 q=p;
    float scale=3.35-.91*k;
    q=q*scale+vec2(9.*k+.15*sin(time*.52+k+q.y),13.*k-time*(.12+.022*k));
    vec2 id=floor(q);
    float rnd=hash21(id);
    vec2 pos=fract(q)-.5-.308*(vec2(hash21(id+9.),hash21(id+3.))-.5);
    pos=turn(.18*sin(rnd*25.+.8*time))*pos;
    pos/=(.073+.091*sq(rnd));
    float d=length(pos);
    float vis=smoothstep(.36,.62,rnd)*smoothstep(-1.,-.63,p.y);
    float b=abs(pos.x)/max(.42,.61+.10*pos.y);
    float body=max(b,abs(pos.y+.045*b*b));
    vec3 paper=mix(primary,vec3(1.42,.16,.02),.72);
    paper=mix(gold(),paper,smoothstep(-.9,.72,pos.y));
    float flame=exp(-length(pos+vec2(.0,.77))*3.5)*(.95+.17*cos(rnd*87.+time*4.)+music.w*.4);
    c=mix(c,paper+3.5*flame,(1.-smoothstep(.94,1.04,body))*vis);
    c+=gold()*(.65*halo(d,.94)+flame)*vis*(1.-smoothstep(1.15,2.08,d));
  }
  return c;
}
`,
  'dune-sea': `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=screen(uv);
  vec2 sun=distant(ray)-vec2(.0,.32);
  vec3 amber=mix(primary,vec3(1.15,.49,.13),.59);
  vec3 rose=mix(secondary,vec3(.84,.24,.24),.43);
  vec3 c=mix(amber*1.64,rose*.45,smoothstep(-.22,1.2,p.y));
  c+=gold()*halo(length(sun),2.9)+vec3(1.9,1.55,.95)*disk(length(sun),.194);
#ifdef SPATIAL
  c+=.32*vec3(1.,.58,.42)*fbm3(vec2(p.x*2.+time*.05,p.y*18.));
  c+=.68*gold()*halo(length(sun)-.21,16.);
  const int count=9;
#else
  c+=gold()*.34*band(length(sun)-.285,.002);
  c+=gold()*.34*band(length(sun)-.25,.003);
  const int count=6;
#endif
  for(int i=0;i<count;i++){
    float k=float(i)/float(count-1);
    vec2 q=plane(ray,-5.+7.6*k);
    float x=q.x*(1.46-.62*k)+.046*time+float(i)*1.93;
    float ridge=p.y+.015+k*.85-(.08+.28*k)*sin(x*2.7)-.055*sin(x*4.8+.72);
    float light=.5+.5*cos(2.7*x);
#ifdef SPATIAL
    float aeolian=fbm2(vec2(x*7.+ridge*3.-.15*time,ridge*18.));
    float r=(x*.52+ridge+.043*sin(7.*x)-aeolian*.017)*151.-1.25*time;
    float sand=.85+.24*aeolian+.092*sin(r)*k+.087*grain(uv);
    float shade=smoothstep(.39,.57,light+.34*ridge);
    vec3 face=mix(rose*.24,amber*1.26,shade)*sand;
    face+=gold()*(.23+.45*light)*exp(-abs(ridge)*26.);
    c+=amber*.64*halo(ridge,21.)*aeolian;
    c+=gold()*stars(q-vec2(time*.13,.02*time),41.)*halo(ridge,8.)*k;
#else
    vec3 face=mix(rose*.43,amber*1.3,step(.45,light+.32*ridge));
    face+=gold()*.29*band(sin(136.*ridge+.23*time),.13);
#endif
    face=mix(amber+vec3(.33,.21,.18),face,smoothstep(-.12,.48,k))*(1.06-.81*k);
    c=mix(c,face,disk(ridge,0.));
    c+=gold()*halo(ridge,196.)*(.33+.31*music.y);
  }
  return c;
}
`,
  'ink-valley': `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=screen(uv),sky=distant(ray);
  vec3 mist=mix(vec3(.67,1.27,1.22),primary,.33);
  vec3 ink=mix(deep,vec3(.022,.085,.113),.58);
  vec3 c=mist*(.87-.53*p.y)+secondary*.12;
  float moon=length(sky-vec2(.08,.31));
  c+=vec3(2.4,1.9,1.38)*disk(moon,.154)+gold()*.29*halo(moon,3.);
  for(int i=0;i<7;i++){
    float k=float(i)/6.;
    vec2 q=plane(ray,6.9*k-4.6);
    float x=q.x*(1.96-.96*k)+.012*time+13.6*k;
    float n=fbm4(vec2(x*1.83,31.*k));
    float h=-.035-1.01*k+.86*(n-.42)+.34*min(1.6,abs(q.x))+.08*sin(x*11.);
    float g=fbm2(vec2(x*32.,p.y*9.));
    vec3 rock=ink+mist*.16*g;
    float cloud=fbm3(vec2(q.x*2.7-time*.081,p.y*12.+8.*k));
    rock=mix(rock,mist,(1.-k)*.64);
    c=mix(c,rock,disk(p.y,h));
    c=mix(c,mist,.58*(1.-k)*smoothstep(.22,.77,cloud)*halo(p.y-h+.17,2.6));
  }
  for(int i=0;i<7;i++){
    float k=float(i);
    vec2 bird=sky-vec2(-.48+.12*k+.31*sin(time*.18),.24+.14*sin(.83*k+time*.28));
    bird*=22.+3.*k;
    float wing=bird.y-.38*sin(3.3*time+1.2*k)*abs(bird.x)+.4*sq(bird.x);
    c=mix(c,ink,band(wing,.051)*disk(abs(bird.x),.88));
  }
  return c*(1.+.086*grain(uv));
}
`,
  'solar-highway': `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=screen(uv);
#ifdef SPATIAL
  vec2 q=distant(ray);
  float vanishing=.23*sin(.22*time)+.15*eye.x;
  float x=p.x-vanishing;
#else
  vec2 q=p-vec2(.38,0.);
  float x=q.x;
#endif
  float y=p.y+.12;
  vec3 neon=mix(secondary,vec3(.67,.052,1.),.61);
  vec3 pink=mix(primary,vec3(1.,.018,.27),.68);
  vec3 c=night(q)*.74+neon*halo(y,2.24)*.73;
  q.y=p.y-.218;
  float r=length(q);
  float slice=fract(q.y*16.+.094*time);
  float slits=smoothstep(sat(-q.y*1.32)-.1,sat(-q.y*1.32)+.01,slice);
  c+=pink*halo(r,2.7)*1.17;
  c=mix(c,mix(pink*1.6,vec3(3.,1.47,.12),smoothstep(-.38,.37,q.y)),disk(r,.404)*slits);
  for(int i=0;i<3;i++){
    float k=float(i);
    float f=plane(ray,-3.+k*2.).x;
    float h=(.29*fbm3(vec2(f*3.7,k*17.))+.076*k)*smoothstep(.07,1.3,abs(x));
    c=mix(c,neon*(.34-k*.13)+deep*.37,disk(y,h));
    c+=pink*.24*halo(y-h,91.);
  }
  float v=max(.003,-y);
  float z=.34/v;
  float travel=time*.83;
#ifdef SPATIAL
  x-=v*.46*sin(.48*time+z*.8);
  float fog=fbm3(vec2(x*13.,z*14.-travel*21.));
#else
  float fog=.5;
#endif
  float lane=abs(x)*z;
  float grid=min(abs(fract(lane*5.)-.5),abs(fract((z-travel)*2.2)-.5));
  vec3 ground=deep+neon*(.14+.65*band(grid,.016))*(.47+.53*v);
  vec3 road=deep*.78+neon*sq(lane)*fog*1.52;
  road+=pink*(halo(lane-.34,58.)+.3*halo(lane-.34,12.))*(1.3+music.x);
  road+=ice()*band(lane-.291,.004)+gold()*band(lane-.009,.003)*smoothstep(.58,.62,fract(z*1.26-travel*1.26));
  ground=mix(ground,road,disk(lane,.36));
#ifdef SPATIAL
  float lampZ=fract((z-travel)*.74);
  float streak=halo(lane-.42,32.)*(1.-lampZ);
  ground+=ice()*streak*.86+pink*.22*fog*exp(-abs(lane-.33)*7.);
#endif
  c=mix(c,ground,1.-smoothstep(-.006,.0,y));
#ifdef SPATIAL
  vec2 haze=turn(-.39)*distant(ray);
  c+=ice()*.44*halo(haze.y-.44,59.)*halo(haze.x-.11-.76*sin(.29*time),7.)*smoothstep(.28,.49,y);
  // Reflective gate posts race toward the near plane on the two shoulders.
  for(int i=0;i<12;i++){
    float depth=.21+mod(float(i)*.47-time*.83,5.64);
    float side=(p.x-vanishing)*depth-.34*.46*sin(.48*time+depth*.8);
    vec2 lamp=vec2(abs(side)-.46,y*depth+.34);
    float post=max(abs(lamp.x)-.013,abs(lamp.y-.25)-.25);
    float edge=max(abs(lamp.x)-.004,abs(lamp.y-.23)-.218);
    float top=length(lamp-vec2(.0,.49));
    float fade=smoothstep(.17,.43,depth)*(1.-smoothstep(4.8,5.84,depth));
    c=mix(c,deep*.41,disk(post,0.)*fade);
    c+=fade*(ice()*(.54*halo(max(edge,0.),125.)+.17*halo(lamp.x,21.)*disk(abs(lamp.y-.25),.25))+
      pink*halo(top,14.)*(2.+music.w)+vec3(2.)*halo(top,67.));
  }
#endif
  return c+pink*halo(y,35.)*.68+gold()*halo(length(vec2(x*.38,y)),11.)*.61;
}
`,
  'midnight-beacon': `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=screen(uv),q=center(ray);
  vec2 star=distant(ray);
  vec3 water=mix(vec3(.034,.24,.59),secondary,.34);
  vec3 moonlight=ice()+.33;
  vec3 c=night(star)*.66+water*.74*halo(p.y+.31,1.66);
  float moon=length(star-vec2(-.68,.23));
  c+=moonlight*(disk(moon,.136)+.41*halo(moon,5.9));
  float level=p.y+.23;
  float wave=fbm3(vec2(p.x*5.+.44*time,level*77.-1.58*time));
  float w=p.x+(wave-.5)*(.75-level);
  vec3 sea=water*(.082+.49*sq(wave))+ice()*smoothstep(.63,.84,wave)*.31;
  sea+=moonlight*halo(w+.68,7.)*smoothstep(.32,.79,wave);
  sea+=gold()*halo(w-.42,11.)*sq(wave);
  c=mix(c,sea,disk(level,0.));
  vec2 cliff=plane(ray,1.14);
  float coast=-.22-.27*abs(cliff.x-.21)+.28*(fbm4(cliff*3.6)-.34);
  float edge=cliff.y-coast;
  float x=abs(q.x-.102),y=q.y;
  vec3 stone=deep*.56+water*.096;
  c=mix(c,stone,disk(edge,0.)*smoothstep(-.88,-.43,cliff.x));
  float width=.065-.073*y;
  float tower=disk(x,width)*step(-.33,y)*step(y,.284);
  vec3 wall=mix(vec3(.86,.81,.73),primary*.31,step(.52,fract(5.6*y)));
  c=mix(c,wall,tower);
  c=mix(c,deep,disk(x,.089)*band(y-.287,.014));
  c=mix(c,deep,disk(x,.08-.93*(y-.383))*step(.383,y));
  c=mix(c,gold()*2.3,disk(x,.051)*band(y-.341,.037));
  vec2 light=q-vec2(.102,.341);
  float angle=.46*time;
  float direction=cos(angle);
  float beam=halo(light.y-.048*light.x,.98/(.018+.132*abs(light.x)));
  float sweep=smoothstep(-.01,.03,direction*light.x)*abs(direction);
  return c+gold()*(beam*sweep*.82+halo(length(light),12.)*(.78+.43*music.y));
}
`,
} as const
