// Strips are submitted back to front. The terrain grid is denser near the eye.
export const terrain = `
vec3 position(vec2 st){
  float d=mix(15.,1.25,st.y);
  vec2 p=vec2((st.x-.5)*d*2.24,eye.z-d);
  vec2 q=p+vec2(.09*time,.16*time);
  float high=1.-abs(2.*fbm4(q*vec2(.84,.56))-1.);
  float folds=1.-abs(2.*fbm3(q*vec2(2.15,1.35)) - 1.);
  float sweep=sin(p.y*1.84+q.x*.56+.36*sin(q.x*1.53));
  float valley=smoothstep(.18,2.6,abs(p.x+.32+.36*sin(p.y*1.12)));
  float ridge=exp(-pow(abs(p.y+.65+.42*cos(p.x))*1.02,2.));
  float peak=exp(-length((p-vec2(1.4,-.44))*vec2(.44,.81)));
  float rough=(high-.5)*.82+(folds-.5)*.25;
  float h=.08+rough*(.26+valley*.67)+sweep*.17+valley*.45+ridge*(.28+rough*.34)+peak*.88;
  return vec3(p.x,h-.34+music.x*.035,p.y);
}
`

export const terrainSky = `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=(uv-vec2(focus.x-.132,.718))*vec2(res.x/res.y,1.);
  float sun=length(p);
  float hazy=exp(-abs(p.y+.14)*4.);
  float mist=fbm3(vec2(ray.x*4.+time*.045,ray.y*13.));
  vec3 c=mix(secondary*.42,primary*.84,hazy)+secondary*.27*mist;
  c+=mix(primary,vec3(1.,.59,.33),.56)*exp(-sun*3.7)*1.65;
  c+=vec3(1.,.83,.52)*(1.-smoothstep(.077,.079,sun))*(2.+music.w*.44);
  c+=vec3(.81,.56,.48)*pow(mist,4.)*exp(-abs(p.y+.015)*7.)*2.;
  // Thin backlit cirrus, with a long glint immediately above the pass.
  vec2 sky=vec2(ray.x*4.9+time*.029,ray.y*26.6);
  float cirrus=fbm4(sky+mist*1.35);
  float blow=fbm2(sky*2.3+cirrus);
  float band=exp(-abs(p.y+.042+.063*mist)*8.7);
  vec3 gold=mix(primary,vec3(1.,.64,.28),.67);
  c*=.87+.13*smoothstep(.0,.47,mist);
  c+=gold*pow(cirrus,3.)*band*1.12;
  c=mix(c,gold*(.23+.88*blow),smoothstep(.51,.84,cirrus+.25*blow)*band*.74);
  c+=gold*exp(-abs(p.y+.059)*145.-abs(p.x)*3.8)*.42;
  c+=skyStars(ray.xy,1.3)*smoothstep(.67,1.,uv.y)*.36;
  return c;
}
`

export const terrainMaterial = `
vec3 material(vec3 p,vec3 n,vec2 grid){
  vec3 key=normalize(vec3(-.67,.43,-.65));
  float facet=clamp(dot(key,n)*.86+.24,0.,1.);
  float sun=smoothstep(.08,.89,facet);
  float crag=fbm3(p.xz*23.+p.y*3.);
  float snow=smoothstep(.98,1.42,p.y+crag*.32)*smoothstep(.24,.93,n.y);
  float depth=smoothstep(.82,13.,eye.z-p.z);
  float valley=exp(-max(0.,p.y)*1.42);
  float haze=clamp(depth*.96+valley*.27+.04*crag,0.,.95);
  vec3 rim=mix(primary,vec3(1.,.68,.44),.49);
  vec3 rock=deep*.82+secondary*.052+rim*sun*(.12+crag*.36);
  rock+=mix(primary,vec3(.95,.82,1.),.76)*snow*(.12+sun*1.32);
  float facing=exp(-abs(grid.x-focus.x)*4.);
  vec3 fog=mix(secondary,primary,depth*.97)*(.19+depth*.82)+rim*(.19+depth)*facing;
  vec2 wind=p.xz*vec2(.94,.61)+vec2(time*.063,-time*.021);
  float cloud=fbm3(wind+.33*crag);
  float fill=smoothstep(.14,.61,cloud)*exp(-abs(p.y-.43*cloud)*5.);
  fog+=mix(rim,vec3(1.,.69,.51),.52)*fill*(.38+.47*facing);
  vec2 sky=grid-vec2(focus.x-.132,.718);
  float shafts=fbm3(vec2(atan(sky.x,abs(sky.y))*8.,time*.043));
  vec3 light=rim*(.22+.39*depth)*pow(shafts,3.)*exp(-length(sky)*3.);
  return (mix(rock,fog,haze)+fog*facing*.28*valley+light+fog*fill*.5)*(.34+.66*smoothstep(1.3,5.4,eye.z-p.z));
}
`

export const contours = `
vec3 position(vec2 st){
  float d=mix(12.,.42,st.y);
  vec2 p=vec2((st.x-.5)*d*2.2,eye.z-d);
  vec2 q=p+vec2(.1*time,-time*.3);
  float peak = exp(-dot((p-vec2(1.,.23))*.66,(p-vec2(1.,.23))*.66));
  float h = .29*sin(1.78*q.x+.66*sin(q.y*1.79))+.28*sin(q.y*2.16+p.x*.84)
      +.34*cos(length(p+vec2(1.85,-1.3))*2.77-time*.57);
  h+=.15*sin(q.y*3.15-q.x*1.24)+peak*(.93+.18*music.x);
  return vec3(p.x,h*.72-.08,p.y);
}
`

export const contourSky = `
vec3 shade(vec3 ray,vec2 uv){
  vec2 p=(uv-focus)*vec2(res.x/res.y,1.);
  float halo=exp(-length(p*vec2(.9,2.8))*3.);
  vec3 col=deep*.63+primary*.16*halo+secondary*.16*exp(-abs(uv.y-.55)*7.);
  // A distant bank of narrow beams peaks independently over the moving surface.
  float node=(ray.x+.055*eye.x)*72.;
  float id=floor(node);
  float f=hash21(vec2(id,13.));
  float level=.08+.19*pow(f,2.)+.042*sin(id*.48+time);
  float energy=.57+.42*sin(time*.87+id*.21)+.42*music.x;
  float y=uv.y-.49;
  float dx=abs(fract(node)-.5);
  float beam=exp(-dx*9.)*exp(-max(.0,y)*11.);
  beam*=1.-smoothstep(.0,level,y);
  float glint=exp(-abs(y-level)*170.-dx*11.);
  col+=mix(primary,secondary,f)*(beam*.83+glint*.94)*(.25+.73*f)*energy;
  col+=primary*.38*exp(-abs(y)*10.)*(.3+f*.47);
  return col+skyStars(ray.xy,.93)*.63;
}
`

export const contourMaterial = `
float isoline(float x,float thickness){
  float dx=max(.0001,fwidth(x));
  float delta=abs(fract(x-.5)-.5);
  return (1.-smoothstep(thickness*.5,thickness*1.5,delta/dx))*(1.-smoothstep(.42,.87,dx));
}
vec3 material(vec3 p,vec3 n,vec2 grid){
  float depth=smoothstep(1.,11.6,eye.z-p.z);
  float along=p.z*5.9+p.y*2.1+.27*sin(p.x*3.)-time*.65;
  float height=p.y*13.+.25*p.x+time*.21;
  float stripe=isoline(height,.77);
  float ridge=isoline(height*.2,1.34);
  float thread=isoline(along,.49)*.26;
  float dots=isoline(p.x*7.8,.83)*isoline(along,1.25);
  float pulse=exp(-abs(sin(p.z*.74+time*.82)) * 9.)*(.74+music.w*.6);
  vec3 laser=mix(secondary,primary,.5+.5*sin(p.z*.86+p.x+time*.28));
  float sheen=pow(max(0.,1.-abs(dot(n,normalize(eye-p)))),2.);
  vec3 c=deep+laser*(.10+.14*p.y+sheen*.35+.33*pulse);
  c+=laser*(stripe*.86+thread+ridge*1.13+dots)*(1.08+music.y+.91*pulse);
  c+=vec3(.51,.81,.95)*(dots*.86+stripe*pulse+.61*ridge);
  float scan=length((p.xz-vec2(1.,.23))*vec2(.87,1.));
  float crest=abs(sin(scan*1.01-time*.64));
  float ripple=exp(-crest*16.)*(.73+music.x*.64);
  c+=vec3(.42,.87,1.)*ripple*(.26+stripe*1.7+ridge*2.2+dots*2.7);
  return mix(c,primary*.23+secondary*.11,depth*.86);
}
`

export const silk = `
vec3 position(vec2 uv){
  vec2 q=(uv-.5)*vec2(max(12.8,5.85*res.x/res.y),6.5);
  float c=.86*q.x+.54*q.y;
  float d=.54*q.x-.86*q.y;
  float a=c+.49*sin(d*1.34+c*.43+.32*time)+.38*sin(.89*d+.74*c+time*.27);
  float t=a*3.19+time*.37;
  float z=.48*sin(t)+.16*sin(t*2.-.69)+.047*cos(3.*t+.27*d);
  z+=.37*cos(c*1.73-.93*d+.21*time)+.19*sin(d*1.77+time*.42);
  return vec3(q,z*(.86+music.x*.095));
}
`

export const silkMaterial = `
vec3 material(vec3 p,vec3 n,vec2 grid){
  vec3 view=normalize(eye-p);
  vec3 light=normalize(vec3(.52+.35*sin(time*.21),.72,.45));
  vec3 bounce=normalize(vec3(-.82,-.28,.54));
  float ndl=max(0.,dot(n,light));
  float fresnel=pow(max(.0,1.-abs(dot(view,n))),2.8);
  float ao=smoothstep(-1.1,.58,p.z);
  float warp=dot(normalize(vec3(.54,-.86,.11)),normalize(light+view));
  // Filter both thread directions as the fabric turns away from the lens.
  vec2 weave=vec2(dot(p,vec3(.84,.56,.044)),dot(p,vec3(.56,-.84,.15)))*179.;
  vec2 aa=1.-smoothstep(vec2(1.),vec2(3.14),fwidth(weave));
  float strand=.5+.5*cos(weave.x)*aa.x;
  float weft=.5+.5*cos(weave.y)*aa.y;
  float shine=pow(max(0.,dot(n,normalize(light+view))),13.)*(.94+.06*strand);
  float gleam=pow(max(0.,dot(n,normalize(bounce+view))),21.);
  vec3 dye=mix(primary,secondary,.32+.27*sin(p.y*.87+p.z+time*.21));
  vec3 c=deep*.54 + dye*(.08+.85*ndl*ndl+fresnel*.43)*(.2+.96*ao);
  c+=mix(dye,vec3(1.,.84,.73),.54)*shine*(.55+.49*ao+music.y*.29)*(1.-.53*abs(warp));
  c+=secondary*(.76*gleam+.39*fresnel)*ao*(.96+music.z*.42);
  vec3 halfDir=normalize(light+view);
  vec3 fiber=normalize(vec3(.56,-.84,.15)-n*dot(n,vec3(.56,-.84,.15)));
  float aniso=pow(clamp(1.-abs(dot(fiber,halfDir)),.0,1.),19.);
  float thread=.896+.062*strand+.042*weft;
  vec3 glint=mix(dye,vec3(1.,.73,.53),.63);
  c+=glint*aniso*thread*ao*(.21+.56*ndl);
  c+=glint*pow(shine,5.)*thread*(.36+.29*music.w);
  return c*thread*(.79+.29*smoothstep(-3.,2.,p.x));
}
`
