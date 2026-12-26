import { box, surface } from './geometry'

// Stable foundations, measured vertical envelopes. A second inverted set of
// the same bars reflects the soundscape on the glass plaza below.
export const skyline = surface(1, 1, 6*37*4*2, box + `
vec3 form(vec2 t,float id){
  vec3 face=cube(t,id);
  float block=floor(id/6.);
  float row=mod(floor(block/37.),4.);
  float column=mod(block,37.)-18.;
  float noise=hash21(vec2(column,row));
  float sweep=.5+.5*sin(column*.41-time*1.3+row*.89);
  float level=mix(music.x,music.z,abs(column)/18.);
  float sound=.17*level+.12*music.y+.06*music.w;
  float height=.28+.54*noise+.19*sweep+.064*sin(time*1.57+noise*17.)+sound;
  height*=.61+.58*row+.21*cos(.49*column);
  float x=(column-.47*mod(row,2.))*.338;
  float y=(face.y+1.)*.5*height;
  if(block>=148.)y=-y*.89;
  vec3 p=vec3(x+face.x*.134,y,-row*.88+face.z*.159);
  p.xz=turn(-.178+.093*sin(time*.18))*p.xz;
  p.yz=turn(.213)*p.yz;
  return p+vec3(-.36,-1.06,.08);
}
`, `
vec3 finishModel(vec3 p,vec3 n,vec3 view,vec2 t,float id){
  float block=floor(id/6.),face=mod(floor(id*.5),3.);
  float k=mod(block,37.);
  float row=mod(floor(block/37.),4.);
  float noise=hash21(vec2(k,row));
  float y=face<1.?t.y:face<2.?t.x:mod(id,2.);
  float u=face<1.?t.x:t.y;
  float phase=k*.29+row*.61-time*.31;
  vec3 blue=mix(primary,vec3(.018,.64,1.63),.72);
  vec3 violet=mix(secondary,vec3(1.32,.026,.58),.71);
  vec3 c=mix(blue,violet,.5+.49*sin(phase+.63*y));
  float wall=step(.0,n.z)*.62+.38;
  float edge=halo(u,38.)+halo(1.-u,38.);
  float cell=fract(y*floor(6.+5.*row+noise*4.));
  float window=smoothstep(.16,.25,cell)*smoothstep(.02,.13,u)*(1.-smoothstep(.87,.98,u));
  float band=.35+.48*noise+.26*sin(y*3.+k+time);
  float flash=halo(y-(.63+.32*cos(phase*2.3)),12.);
  vec3 col=c*(.18+.51*window*band+.36*flash)*(.29+.72*y)*wall;
  col+=c*(edge*.91+halo(1.-y,72.)*1.17);
  col+=vec3(.78,.97,1.19)*((face>=2.?.83:0.)+.16*edge+.29*flash*window);
  col*=.52+.63*abs(dot(n,view));
  if(block>=148.)col=mix(col*(.52+.24*sin(p.y*119.)),vec3(.022,.013,.056),smoothstep(.0,.96,y));
  return col;
}
`)

// Stones are cut as independent front and back facets. Each tier turns at
// its own pace, with gold seams at the edges of the two concentric settings.
export const jewels = surface(10, 6, 12*4, `
vec3 form(vec2 t,float id){
  float k=floor(id/12.);
  float a=id*TAU/12.+.262*mod(k,2.)+time*(.046-.014*k);
  float u=2.*t.x-1.,v=t.y*2.-1.;
  float x=k<1.?.239:k<2.?.683:k<3.?1.119:1.409;
  float w=k<1.?.191:k<2.?.412:k<3.?.36:.18;
  float ridge=1.-abs(v);
  float thickness=1.-abs(u);
  float span=(.35+.65*ridge)*(.071+.085*k);
  float z=.41-.173*k+(.34-.04*k)*min(ridge,thickness)+.052*cos(2.*a+time*.6);
  vec3 p=vec3(x+v*w,u*span,z);
  p.xy=turn(a)*p.xy;
  p.xz=turn(.19*sin(time*.28))*p.xz;
  p.yz=turn(.19*cos(time*.23))*p.yz;
  return p;
}
`, `
vec3 finishModel(vec3 p,vec3 n,vec3 view,vec2 t,float id){
  float k=floor(id/12.);
  vec3 mirror=reflect(-view,n);
  vec3 tint=mix(vec3(.016,.27,1.06),vec3(.019,1.36,.91),.5+.5*cos(id*2.62));
  if(k==.0||k==3.)tint=mix(vec3(1.57,.34,.012),primary,.37);
  if(k==2.)tint=mix(secondary,vec3(.66,.027,.53),.41);
  vec2 s=abs(2.*t-1.);
  float edge=1.-max(s.x,s.y);
  float facet=abs(s.x-s.y);
  float gold=halo(edge,53.)+.41*halo(facet,61.);
  float wave=dot(mirror,vec3(.74,.6,-.27))+.21*sin(.54*time+.4*id);
  float glow=.23+.68*sq(wave)+.36*sq(sin(4.7*wave));
  float streak=pow(sat(1.-abs(wave-.34+.22*t.y)),23.);
  vec3 c=tint*(glow+.31*sq(s.x));
  c+=vec3(.91,.94,1.28)*(1.27*streak+.22*halo(facet,21.));
  c+=vec3(1.49,.84,.24)*gold*(.91+.31*music.z);
  return mix(vec3(.064,.018,.014),c,smoothstep(.0,.033,edge));
}
`)
