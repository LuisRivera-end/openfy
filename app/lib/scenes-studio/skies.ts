// Spatial backdrops and analytic surfaces. Distances are measured in camera space.
const optics = `
float pointStar(vec2 p,float radius){
  vec2 d=abs(p)/radius;
  float r=length(d);
  return 2.7*exp(-r*137.)+.69*exp(-r*18.)+1.28*exp(-min(d.x,d.y)*375.-r*24.);
}
float fractal(vec2 p){
  return .68*fbm4(p)+.24*fbm3(p*13.73+17.)+.08*fbm2(p*71.9);
}
`

export const skies = {
  'spiral-galaxy': optics + `
vec3 shade(vec3 ray,vec2 uv){
  vec2 sky=distant(ray);
  vec3 col=night(sky)*.46;
  vec3 cold=mix(vec3(.14,.49,1.63),secondary,.23);
  vec3 hot=mix(vec3(1.76,.54,.16),primary,.11);
  vec3 n=normalize(vec3(-.31,.59+.08*sin(.11*time),.71));
  vec3 u=normalize(cross(vec3(0.,1.,0.),n));
  vec3 v=cross(n,u);
  vec3 hit=eye-ray*(dot(eye,n)/min(-.12,dot(ray,n)));
  vec2 q=turn(-.032*time-.34)*vec2(dot(hit,u),dot(hit,v))*.397;
  float r=length(q);
  float angle=atan(q.y,q.x)+4.58*log(r+.121);
  // Narrow streams of dust and stars follow the same logarithmic arms.
  vec2 noise=vec2(fbm3(q*6.),fbm3(q*8.+27.));
  vec2 gas=q+.096*noise;
  float fluff=fractal(gas*13.);
  float arm=angle*2.+noise.x*1.69+.47*sin(3.*angle+2.*r)+1.74*fluff;
  float blue=pow(.5+.5*cos(arm),2.21);
  float red=pow(.5+.5*cos(arm+.81),7.);
  float dust=pow(.5+.5*cos(arm-.772+fluff*2.41),6.)*sat(1.12*fluff);
  float fade=(1.-smoothstep(.66,1.48,r))*exp(-r*.87);
  float sparkle=stars(q,99.)+stars(q+1.63,167.)*.83;
  float knots=pow(sat(1.22*fractal(gas*26.)),4.);
  vec3 nebula=mix(primary,cold,.73)*(.11+blue*(.21+2.73*sq(fluff)));
  nebula+=mix(vec3(1.,.083,.24),primary,.38)*red*(.86*fluff+1.57*knots);
  nebula+=vec3(.81,.92,1.39)*(sparkle*(.23+blue*5.12)+knots*blue*2.96);
  nebula+=hot*exp(-r*5.81)*(1.42+fluff*2.1);
  col+=nebula*fade*(1.-dust*.94);
  col+=vec3(2.7,2.16,.92)*exp(-r*17.)+gold()*pointStar(center(ray),1.04)*(.87+music.w*.27);
  col+=vec3(.68,.85,1.21)*(.82*stars(plane(ray,1.6),9.)+.47*stars(sky,64.));
  col+=cold*.57*pointStar(sky-vec2(-.72,.43),1.12)+hot*.64*pointStar(sky-vec2(.59,-.41),.86);
  return col;
}
`,
  pulsar: optics + `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=turn(.54+.14*cos(.28*time))*center(ray);
  vec3 blue=mix(ice(),primary,.53);
  vec3 c=night(distant(ray))*.54;
  float r=length(p),a=atan(p.y,p.x);
  float dust=fractal(p*3.2+fbm3(p*3.)+time*.018);
  c+=secondary*pow(dust,3.)*2.8*halo(r-.63,1.93);
  vec2 jet=vec2(p.x,abs(p.y));
  float plasma=fbm3(vec2(jet.x*47.,jet.y*8.-time*2.7));
  float x=jet.x+.061*jet.y*sin(17.*jet.y-2.24*time);
  c+=blue*halo(x,7./(.23+jet.y))*plasma*(1.68+music.x);
  c+=ice()*halo(x+.036*jet.y*cos(47.*jet.y-time*4.),37.)*1.41;
  for(int i=0;i<12;i++){
    float k=float(i);
    vec2 q=turn(.54+.14*cos(.28*time))*plane(ray,-.96+.17*k);
    float phase=.7*k+.48*time;
    float h=.21+.18*sin(phase);
    float path=length(vec2(abs(q.x)-h,q.y*1.53))-h-.043;
    c+=mix(primary,secondary,.41+.39*cos(phase))*(.44*halo(path,191.)+.092*halo(path,24.));
  }
  float pulse=fract(time*.32);
  c+=blue*(1.-pulse)*halo(r-.23-pulse*.91,73.)*(.32+music.w);
  float d=length(p*vec2(.91,4.2));
  c+=vec3(.51,.26,1.18)*halo(d-.62,9.)*sq(dust);
  if(r<.185){
    vec3 n=vec3(p/.185,sqrt(sat(1.-sq(r/.185))));
    float flare=fractal(n.xy*4.+n.z*2.+vec2(0.,time*.39));
    c=mix(blue*.22,ice()*2.3,smoothstep(.31,.68,flare))+.89*pow(1.-n.z,2.);
  }
  c+=ice()*(.93*halo(r-.185,36.)+.62*halo(p.y,86.)*halo(p.x,3.));
  return c+.37*blue*halo(r,1.92);
}
`,
  'sky-lanterns': optics + `
vec3 shade(vec3 ray,vec2 uv){
  vec2 sky=distant(ray),p=screen(uv);
  vec3 jade=mix(vec3(.009,.64,.52),secondary,.12);
  vec3 c=night(sky)*.57+vec3(.014,.028,.094);
  for(int i=0;i<3;i++){
    float k=float(i);
    vec2 v=plane(ray,-5.+k)*.64;
    float arc=v.y-.49-.18*sin(v.x*2.+.27*time+k*.62)-.093*cos(v.x*5.71-.51*time)-.139*k;
    float f=.39+.9*fbm2(vec2(v.x*54.+k*13.+time*.51,v.y));
    c+=jade*f*(.12*halo(arc,4.6)+.29*halo(arc,13.)+.064*halo(arc,85.));
  }
  float y=p.y+.39;
  c+=vec3(.49,.114,.075)*halo(y,2.43);
  for(int i=0;i<4;i++){
    float k=float(i);
    vec2 q=plane(ray,-4.2+k*1.52);
    float h=.56*(1.-k*.21)*fbm4(vec2(q.x*2.3,k*17.));
    c=mix(c,vec3(.067,.08,.161)*(1.-.26*k),disk(y,h));
    float windows=stars(q*vec2(1.,1.4),23.);
    c+=gold()*windows*smoothstep(.0,.08,h-y)*.89;
  }
  float ripple=fbm3(vec2(8.*p.x,87.*y-time*.84));
  if(y<0.){
    vec3 river=vec3(.022,.037,.083)+.047*jade*ripple;
    float lights=pow(fbm2(vec2(11.*sky.x+ripple*.27,15.)),3.);
    river+=gold()*lights*sq(ripple)*3.12;
    c=river;
  }
  // Distant embers fade to zero well inside each cell.
  c+=gold()*stars(sky-vec2(.008,.046)*time,12.)*1.65*smoothstep(-.41,.17,p.y);
  return c;
}
`,
  'ink-valley': optics + `
float crags(float x,float seed){
  float peaks=fbm4(vec2(1.44*x,seed));
  return .13+.91*smoothstep(.24,.74,peaks)+.086*fbm3(vec2(x*11.,seed));
}
vec3 shade(vec3 ray,vec2 uv){
  vec2 sky=distant(ray),p=screen(uv);
  float y=p.y+.46;
  vec3 sun=vec3(1.71,1.09,.54);
  vec3 jade=mix(primary,vec3(.043,.21,.208),.79);
  vec3 mist=mix(ice(),vec3(.58,.89,.72),.66);
  float d=length(sky-vec2(-.06,.28));
  float cloud=fractal(sky*vec2(2.8,7.6)+vec2(.022*time,0.));
  vec3 c=mix(mist*.78,jade*.37,smoothstep(.02,1.15,p.y));
  c+=sun*(1.28*disk(d,.19)+.92*halo(d,3.17))*(.49+cloud);
  c+=mist*.48*cloud;
  for(int i=0;i<6;i++){
    float k=float(i)/5.;
    vec2 q=plane(ray,-6.+7.8*k);
    float x=q.x*(.69+.76*k)+13.*k;
    float face=fbm3(vec2(x*12.6+q.y*1.4,q.y*1.56));
    float h=crags(x,k*61.)*(.81+k*.72)+.029*face;
    h*=.43+.67*smoothstep(.04,.91,abs(q.x+.15));
    h+=.39-.83*k;
    float rough=fractal(q*vec2(37.,4.73)+face);
    float slope=sat(.53+6.*(h-crags(x-.028,k*61.)*(.81+k*.72)*(.43+.67*smoothstep(.04,.91,abs(q.x+.15)))-.39+.83*k));
    vec3 rock=mix(vec3(.011,.023,.043),jade*1.36,sq(rough)*1.71);
    rock+=gold()*.44*sq(slope)*rough*sat(.5+q.x*.54);
    rock=mix(rock,mist*.91,(1.-k)*.71);
    float f=y-h+(rough-.51)*.088;
    c=mix(c,rock,disk(f,.0)*step(.0,y));
    float fog=fbm3(vec2(q.x*2.3-time*.07,y*12.+k*31.));
    c=mix(c,mist,.71*fog*halo(y-.22+.26*k,4.1)*(1.-.71*k));
  }
  if(y<0.){
    float ripple=fractal(vec2(6.*sky.x,104.*y+time));
    c=jade*.48+mist*sq(ripple)*1.14+sun*halo(sky.x+.06+.43*(ripple-.55),8.)*sq(ripple);
  }
  // Stand of pines on the near bank. The ridge is at the foot of the pagoda.
  vec2 m=plane(ray,1.25)-vec2(.51,0.);
  float ground=m.y+.128+max(0.,abs(m.x)-.119)*.65-.063*fractal(m*5.);
  float trunk=floor(m.x*31.);
  float h=.027+.129*hash21(vec2(trunk,9.12));
  float branch=abs(fract(m.x*31.)-.5);
  float green=h*(1.-1.32*branch)+.023*sin(ground*181.);
  float pine=green*smoothstep(.142,.32,abs(m.x));
  vec3 leaf=jade*(.072+.44*fractal(m*vec2(48.,13.)))+deep*.64;
  leaf+=sun*.13*halo(ground-pine,27.)*step(m.x,0.);
  c=mix(c,leaf,disk(ground,pine)*disk(abs(m.x),1.56));
  c+=sun*.19*halo(length(m-vec2(.0,.07)),6.);
  for(int i=0;i<7;i++){
    float k=float(i);
    vec2 q=(sky-vec2(-.68+.107*k+.235*sin(.21*time),.11+.111*sin(k*.86+.17*time)))*(21.+k*3.);
    float wing=q.y-.41*sin(time*3.14+k)*abs(q.x)+.37*sq(q.x);
    c=mix(c,deep,.92*band(wing,.037)*disk(abs(q.x),.81));
  }
  return c;
}
`,
  'midnight-beacon': optics + `
// The lighthouse, its foundation, both beams and the keeper's cottage share one
// world-space anchor. Sea and distant headlands move behind it.
vec3 shade(vec3 ray,vec2 uv){
  vec2 sky=distant(ray),p=screen(uv);
  vec2 q=center(ray)-vec2(.22,-.33);
  vec3 blue=mix(vec3(.044,.125,.29),secondary,.13);
  vec3 moonlight=vec3(.74,.97,1.38);
  vec3 c=night(sky)*.56+blue*(.18+.74*halo(p.y+.31,1.7));
  vec2 moon=sky-vec2(-.54,.18);
  float r=length(moon);
  float crater=fractal(moon*23.+.25);
  c+=moonlight*(.46*halo(r,4.6)+(.92+.98*crater)*disk(r,.164));
  float cloud=fractal(vec2(sky.x*1.17-time*.026,sky.y*4.68)+.61*fbm3(sky*2.6));
  c=mix(c,blue*(.18+.91*cloud)+moonlight*.42*halo(r,3.),smoothstep(.42,.71,cloud)*.95);
  float y=p.y+.36;
  for(int i=0;i<3;i++){
    float k=float(i);
    vec2 a=plane(ray,-6.+k*1.57);
    float hill=.21*fbm4(vec2(a.x*1.84,17.*k))+.022*k;
    hill*=smoothstep(.25,1.69,abs(a.x+.87));
    c=mix(c,blue*(.37-.115*k),disk(y,hill));
  }
  float w=fractal(vec2(sky.x*8.+.48*time,p.y*114.+time*1.44));
  float reflection=sky.x+.54+(w-.53)*(.49-1.29*y);
  vec3 sea=blue*(.092+.73*sq(w))+moonlight*(.8*halo(reflection,6.)+.27)*smoothstep(.36,.75,w);
  sea+=gold()*1.35*halo(q.x+(w-.5)*.9,8.)*sq(w);
  c=mix(c,sea,disk(y,0.));
  float x=abs(q.x);
  float rough=fractal(q*vec2(18.,6.2));
  vec2 light=q-vec2(.0,.717);
  vec2 home=q-vec2(-.22,.086);
  if(abs(home.x)<.133&&abs(home.y)<.071){
    c=blue*.79+gold()*band(home.y,.024)*step(.55,fract(home.x*17.))*.96;
  }
  if(abs(home.x)<.152&&abs(home.y-.097+abs(home.x)*.36)<.037)c=vec3(.18,.034,.019);
  float ground=-.107-.79*max(.0,x-.334)+.077*(fractal(q*4.)-.41);
  float base=ground+.145+(.094*rough-.051)*smoothstep(.11,.5,x);
  float cliff=(q.y-base);
  float slope=fractal(vec2(q.x*34.+5.12*q.y+2.*rough,q.y*11.));
  float foam=q.y+.37+.066*(w-.5)-.176*x;
  float outcrop=max(cliff,max(x-.917-.22*rough,-foam));
  vec3 rock=vec3(.007,.016,.024)+blue*pow(slope,3.)*1.91+moonlight*sq(rough)*halo(cliff,9.)*.39;
  rock+=gold()*halo(cliff,19.)*halo(q.x+.22,5.21)*rough;
  c=mix(c,rock,1.-smoothstep(.0,.006,outcrop));
  c+=moonlight*.83*halo(foam,25.)*w*(1.-smoothstep(.32,.86,x));
  float angle=time*.44+.65;
  float sweep=cos(angle),aim=light.y-.081*light.x*sin(angle);
  float cone=abs(aim)/(.013+abs(light.x)*.117);
  float beam=exp(-sq(cone)*1.31)*(.41+.64*cloud)*(.2+.92*abs(sweep));
  beam*=mix(.12,1.,smoothstep(-.08,.08,sweep*light.x));
  return c+gold()*(beam*.91+.36*halo(length(light),8.));
}
`,
  'space-station': optics + `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=distant(ray);
  vec3 c=night(p)*.41;
  vec2 q=p+vec2(1.18,2.34);
  float r=length(q)-2.03;
  float z=sqrt(sat(-r*.99));
  vec2 land=vec2(atan(q.x,q.y)*3.11-time*.013,z*2.48);
  float mass=fractal(land*2.4+fbm3(land*4.));
  vec3 sea=mix(vec3(.014,.048,.128),secondary,.13)+vec3(.0,.074,.21)*sat(q.x+.41);
  vec3 surface=mix(sea,vec3(.052,.136,.142),smoothstep(.49,.56,mass));
  vec2 storm=land*6.+vec2(-time*.03,0.);
  float vapor=fractal(storm+1.67*fbm3(.42*storm));
  surface+=vec3(.56,.73,.81)*smoothstep(.42,.73,vapor);
  surface*=.12+1.24*smoothstep(.0,1.64,q.x+.29);
  surface+=gold()*stars(land,78.)*smoothstep(.48,.61,mass)*(1.-smoothstep(.02,1.58,q.x))*1.12;
  c=mix(c,surface,disk(r,0.));
  c+=vec3(.15,.54,1.39)*(.49*halo(r,11.)+1.37*halo(r,96.));
  c+=gold()*pointStar(p-vec2(.77,.39),1.42);
  return c;
}
`,
  'glass-city': optics + `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=screen(uv);
  vec3 cyan=mix(primary,vec3(.028,.67,1.33),.61);
  vec3 violet=mix(secondary,vec3(.68,.061,.99),.68);
  vec3 c=mix(deep*.39,violet*.28,smoothstep(-.82,.56,p.y));
  float line=p.y+.079;
  c+=mix(cyan,violet,uv.x)*(.26*halo(line,2.1)+.71*halo(line,24.));
  c+=ice()*.38*stars(distant(ray),26.);
  if(line<0.){
    float z=.51/max(.041,-line);
    vec2 q=vec2(p.x*z,z*3.3+time*.28);
    float tile=min(abs(fract(q.x)-.5),abs(fract(q.y)-.5));
    c+=cyan*halo(tile,43.)*.18;
    c+=mix(cyan,violet,.5+.5*sin(p.x*7.+time*.48))*.39*halo(line+.64,6.)*sq(fbm2(p*vec2(13.,163.)));
  }
  return c;
}
`,
  jellyfish: optics + `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=distant(ray);
  vec2 light=p-vec2(.25,1.12);
  float a=atan(light.x,-light.y);
  float shafts=fbm3(vec2(a*27.+sin(.73*time+a*4.),time*.22));
  float water=fractal(vec2(p.x*2.-.21*time,p.y*11.)+shafts);
  vec3 blue=mix(vec3(.014,.26,.41),secondary,.16);
  vec3 c=deep*.33+blue*pow(uv.y,2.)*(.41+water);
  c+=ice()*sq(shafts)*uv.y*.41+ice()*.29*halo(length(light),2.34);
  c+=.26*ice()*stars(p-vec2(.0,.031*time),23.);
  c+=.21*primary*stars(plane(ray,1.68)+vec2(.018,-.12)*time,6.);
  return c;
}
`,
  'lotus-pond': optics + `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=screen(uv),q=center(ray);
  float level=p.y-.71;
  float mist=fractal(vec2(p.x*2.-.034*time,p.y*5.18));
  vec3 jade=mix(vec3(.012,.23,.163),secondary,.17);
  vec3 sun=mix(gold(),primary,.32);
  vec3 c=mix(jade*.28,sun*.59,halo(level,1.74))*(.6+.51*mist);
  c+=sun*halo(length(p-vec2(-.61,.39)),3.1);
  if(level<0.){
    float d=1./max(.083,.12-level);
    vec2 w=vec2(p.x*d,1.94*d);
    float ring=length(vec2(q.x,(q.y+.29)*1.62));
    float ripple=fractal(w*vec2(6.,32.)-vec2(.22,.73)*time);
    float waves=sin(53.*ring-2.8*time+ripple*1.32);
    c=mix(jade*.41,ice()*.36,sq(ripple))*(.72+.12*waves);
    c+=sun*1.3*halo(p.x+.67+(ripple-.5)*1.34,4.)*sq(ripple);
    c+=primary*.46*halo(q.x+(.54-ripple)*1.19,3.)*smoothstep(.21,.77,ripple);
    c+=ice()*.63*halo(ring-.91,45.)*(.51+.48*waves);
    vec2 id=floor(w*1.14);
    vec2 pad=fract(w*1.14)-.5;
    pad=turn(hash21(id)*27.)*pad;
    float radius=length(pad)-.19-.23*hash21(id+3.);
    float a=atan(pad.y,pad.x);
    float mask=(1.-smoothstep(-.02,.0,radius))*(1.-smoothstep(.91,.96,cos(a)));
    c=mix(c,jade*(.21+.64*hash21(id)+.17*sq(sin(a*11.)))+.12*sun*halo(radius,28.),mask*.82);
    c=mix(c,ice()*.72,smoothstep(.73,.85,ripple)*.59);
    c=mix(c,sun*(.56+.49*mist),1.-smoothstep(0.,.38,-level));
  }
  c+=gold()*stars(plane(ray,1.)-vec2(.021,.031)*time,4.3);
  c=mix(c,sun*(.56+.49*mist),halo(level,15.));
  return c;
}
`,
  'silk-rose': `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=center(ray);
  vec3 ruby=mix(primary,vec3(.78,.012,.074),.64);
  float folds=fbm3(turn(-.41)*p*vec2(1.3,6.)+time*.053);
  float d=length(p);
  vec3 c=deep*.34+ruby*(.052+.31*sq(folds))*halo(d-1.1,1.74);
  c+=.16*gold()*stars(plane(ray,1.)-time*.02,6.32);
  return c;
}
`,
  'rose-window': optics + `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=center(ray);
  float r=length(p),a=atan(p.y,p.x);
  float glow=pow(sat(.5+.5*sin(12.*a+time*.39)),4.);
  vec3 c=deep*.41+mix(secondary,primary,.5+.5*cos(6.*a+time*.16))*(.26+.42*glow)*halo(r-.62,2.2);
  c+=ice()*.17*stars(distant(ray),17.);
  c+=gold()*(.38*halo(r-.806,121.)+.24*halo(r-.834,86.));
  return c;
}
`,
} as const
