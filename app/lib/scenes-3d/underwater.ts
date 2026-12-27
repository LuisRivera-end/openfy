// Two counter-propagating ripple fields focus the light above the sand.
export const caustics = `
float ripple(vec2 p, float t) {
  vec2 w = p;
  for(int i=0;i<3;i++){
    float f = 1.+float(i)*.38;
    w += .37*vec2(sin(w.y*f+t)+cos(w.x*.9-t),cos(w.x*f+t)+sin(w.y*1.12-t));
    w = mat2(.80,.60,-.60,.80)*w;
  }
  return abs(sin(w.x+w.y*.32)+.66*cos(w.y*1.55));
}
vec3 shade(vec3 ray,vec2 uv) {
  float t=time*.34;
  vec2 p=vec2((uv.x-focus.x)*res.x/res.y,uv.y-.88);
  float radial=length(p);
  float angle=atan(p.x,-p.y);
  float sun=exp(-radial*4.3);
  vec3 sky=mix(primary,vec3(.12,.93,.85),.39);
  vec3 blue=mix(secondary,vec3(.03,.38,1.),.48);
  vec3 light=mix(sky,vec3(.74,1.,1.),.72);
  vec3 col=deep*.47+(blue*.19+sky*.14)*(.21+uv.y*1.24);
  float up=ray.y+.195;
  float shaft=fbm3(vec2(angle*11.+time*.12,11.3+t*.4));
  shaft=pow(shaft,2.)+.39*pow(vnoise(vec2(angle*68.+t*.7,t*.35)),4.);
  float mist=exp(-radial*1.95)*(.38+.62*uv.y);
  col+=(sky+.29*light)*shaft*mist*2.17;
  col+=light*sun*.94;
  if(up>.112){
    vec3 ceiling=eye+ray*(1.37/max(up,.1));
    vec2 tile=ceiling.xz*vec2(2.,3.);
    float a=ripple(tile,t);
    float b=ripple(tile*1.17+vec2(2.,5.),-t*.82);
    float refraction=fbm3(tile*1.27+vec2(time*.22,-time*.26));
    float pattern=.68*exp(-a*11.)+.73*exp(-b*11.)+.43*exp(-a*b*3.);
    float surface=smoothstep(.113,.55,up);
    float hole=smoothstep(.11,.51,refraction);
    col*=1.-surface*.91*hole;
    col+=(light*pattern*(.62+sun*2.)+sky*exp(-a*2.)*.62+sky*refraction*.64)*surface;
    col+=light*pow(refraction,4.)*surface*(1.6+3.*sun);
  }
  col+=vec3(1.)*exp(-radial*18.)*3.7*(1.+music.w*.26);
  if(ray.y<-.081){
    vec3 bed=eye+ray*(1.23/-ray.y);
    vec2 q=bed.xz*1.36;
    float wave=ripple(q+sin(q.yx*.46),t*.8);
    float bank=fbm3(q*.45);
    float sand=.55+.45*sin(q.x*7.+q.y*15.+bank*18.);
    float pool=exp(-abs(q.x-1.)*.46);
    vec3 tint=blue*(.096+.24*bank)+sky*(.05+.12*sand+.97*exp(-wave*11.))*(.33+bank*1.17);
    col=mix(col,tint*(.35+pool*.99),smoothstep(.081,.49,-ray.y));
  }
  // Successive outcrops frame the channel. Foreground rocks carry flecks of light.
  if(uv.y<.66){
    for(int i=0;i<3;i++){
      float k=float(i);
      vec2 q=eye.xy+ray.xy*((eye.z+6.1-k*4.)/max(.2,-ray.z));
      q/=11.-4.*k;
      float edge=abs(q.x-.09+.049*k);
      float wall=fbm3(vec2(q.x*11.,15.+k*3.1));
      float height=-.215-.073*k+smoothstep(.12+k*.15,.79,edge)*(.16+.16*wall)+wall*.09;
      float grain=fbm2(vec2(q.x*56.,k+64.));
      float h=height+.027*(grain-.5)-q.y;
      if(h<-.005)continue;
      float rock=fbm3(q*vec2(53.,28.)+wall*3.);
      float glint=exp(-abs(h)*32.)*pow(rock,2.);
      float fog=exp(-k*1.97);
      vec3 stone=mix(deep*.56+sky*.025,col,fog*.62)+sky*glint*(.49+rock);
      stone+=blue*.14*rock*rock;
      col=mix(col,stone,smoothstep(-.004,.004,h)*(1.-smoothstep(.49,.66,uv.y)));
    }
  }
  return col;
}
`

// All fish use a single instanced strip. Each cross section runs from the
// belly to the back. Lateral curvature grows towards the fork of the tail.
export const shoalVertex = `
out vec4 tint;
const vec2 outline[11]=vec2[11](
  vec2(.51,.005),vec2(.44,.064),vec2(.31,.116),vec2(.16,.143),
  vec2(.04,.138),vec2(-.036,.124),vec2(-.121,.086),vec2(-.25,.046),
  vec2(-.323,.023),vec2(-.397,.069),vec2(-.51,.139));
void main(){
  float id=float(gl_InstanceID);
  float depth=1.-id/108.;
  vec3 seed=vec3(hash21(vec2(id,42.)),hash21(vec2(id,.42)),hash21(vec2(id,8.12)));
  float group=step(.38,depth);
  float dir=mix(-1.,1.,group);
  float a=seed.x*17.+time*(5.2+seed.y*2.3);
  float x=fract(seed.x+time*.018+group*.37)*2.-1.;
  float curve=x*4.7+time*.23+group*2.1;
  float offset=(seed.y-.5)*(.32+.77*depth);
  float y=.27+.24*sin(curve)+.12*sin(x*7.1+time*.37)+offset;
  float z=1.14-7.3*depth+.29*sin(seed.z*9.+time*.26);
  vec3 center=vec3(dir*x*8.,y*(.93+depth*1.45)-.29+.34*group,z);
  int section=gl_VertexID/2;
  vec2 body=outline[min(section,10)];
  float top=float(gl_VertexID&1);
  body.y*=top*2.-1.;
  if(section==5 && top>.5)body+=vec2(-.057,.065);
  if(section==6 && top<.5)body-=vec2(.018,.052);
  // The last two triangles end at the two tips of the fork.
  if(section==10 && top>.5)body=vec2(-.413,.0);
  if(section==11)body=top>.5?vec2(-.51,.139):vec2(-.397,.069);
  float tail=.52-body.x;
  float sweep=sin(a+body.x*4.7)*tail*tail;
  vec3 bend=vec3(dir*(body.x+.068*abs(sweep)),body.y+body.x*.26*cos(curve),.21*sweep);
  float size=.14+.17*seed.z;
  gl_Position=vp*vec4(center+bend*size,1.);
  float flash=pow(max(.0,sin(seed.z*28.+time*1.37)),20.);
  vec3 scale=mix(deep*.33,mix(primary,vec3(.61,.87,1.),.73),top*(.17+.49*flash));
  scale=darkenBehindLyrics(scale,vec2(.5)+gl_Position.xy/gl_Position.w*vec2(.5,-.5),deep);
  tint=vec4(scale,.79*(1.-depth*.74)*smoothstep(.0,.18,1.-abs(x)));
}
`

export const shoalFragment = `#version 300 es
precision highp float;
in vec4 tint;
out vec4 fragColor;
void main(){fragColor=tint;}
`
