// Convex optical solids in object space. The two intersections define the path through the glass.
export const prism = `
mat2 turn(float a){return mat2(cos(a),sin(a),-sin(a),cos(a));}
vec3 spec(vec3 r){
  float k=sin(r.x*11.+r.y*4.5+time*.24)+.56*sin(r.z*8.);
  vec3 c=mix(primary,secondary,smoothstep(-.13,.12,k));
  float strip=exp(-abs(k)*15.)+exp(-abs(r.x-r.y*1.3)*18.);
  return c*(.17+.75*pow(abs(r.y),3.))+vec3(.94,.98,1.)*strip*2.4;
}
float plane(vec3 p,vec3 v,vec3 n,float w,inout float nearT,inout float farT,inout vec3 enterN,inout vec3 exitN) {
  float dv=dot(v,n);
  float t=(w-dot(p,n))/(abs(dv)<.00001?.00001:dv);
  if(dv<0. && t>nearT){nearT=t;enterN=n;}
  if(dv>0. && t<farT){farT=t;exitN=n;}
  return t;
}
vec3 jewel(vec3 col, vec3 direction,vec3 origin,float scale,float angle){
  vec3 p=(eye-origin)/scale, v=direction;
  mat2 twist=turn(angle), spin=turn(.24*time+angle*1.1);
  p.xy=twist*p.xy; v.xy=twist*v.xy;
  p.yz=turn(.27+.1*sin(time*.27))*p.yz;
  v.yz=turn(.27+.1*sin(time*.27))*v.yz;
  p.xz=spin*p.xz; v.xz=spin*v.xz;
  float a=-100.,b=100.;
  vec3 an=vec3(0.),bn=vec3(0.);
  for(int i=0;i<6;i++){
    float theta=1.04719755*float(i);
    vec3 n=vec3(cos(theta),0.,sin(theta));
    plane(p,v,n,.79,a,b,an,bn);
    plane(p,v,vec3(n.x,.78,n.z),1.18,a,b,an,bn);
    plane(p,v,vec3(n.x,-.82,n.z),1.22,a,b,an,bn);
  }
  if(a>=b || a<0.)return col;
  vec3 point=p+a*v;
  an=normalize(an);bn=normalize(bn);
  vec3 reflectRay=reflect(v,an);
  vec3 internal=refract(v,an,.68);
  vec3 back=reflect(internal,bn);
  float edge=1.-clamp(-dot(v,an),0.,1.);
  float path=b-a;
  vec3 dye=mix(primary,secondary,.5+.47*sin(3.*point.y+time*.32+back.x));
  float light=.16+.84*pow(.5+.5*dot(an,normalize(vec3(.6,.8,.25))),3.);
  vec3 refraction=vec3(spec(back+vec3(.056,0.,0.)).r,spec(back).g,spec(back-vec3(.056,0.,0.)).b);
  vec3 glass=col*.31 + dye*(.06+.7*light)+spec(reflectRay)*(.20+.72*edge);
  glass+=refraction*(.15+path*.36)*(.6+light);
  float stripe=dot(point,normalize(vec3(1.,.32,.14)));
  float shift=stripe+.47*back.y+time*.054;
  vec3 spectrum=.52+.48*cos(shift*13.+vec3(0.,2.,4.));
  glass+=spectrum*pow(.5+.5*sin(shift*11.),8.)*.82*(.24+path);
  vec3 cut=vec3(0.);
  float rim=exp(-path*14.);
  float bevel=0.;
  for(int j=0;j<6;j++){
    float theta=1.04719755*float(j);
    vec2 n=vec2(cos(theta),sin(theta));
    float dist=min(.79,min(1.18-.78*point.y,1.22+.82*point.y))-dot(n,point.xz);
    bevel+=1.-smoothstep(.0,.013/max(scale,.35),dist);
  }
  float seam=exp(-abs(abs(point.y)-.52)*130.);
  cut+=mix(dye,vec3(1.),.72)*(.13+max(0.,bevel-1.)*1.33+seam*1.2+rim*2.5)*(.72+music.z*.64);
  return glass+cut+vec3(.58,.81,1.)*edge*edge*.71;
}
vec3 shade(vec3 ray,vec2 uv){
  vec2 q=(uv-focus)*vec2(res.x/res.y,1.);
  float track=q.y+.21*q.x-.025*sin(time*.3);
  float glow=exp(-abs(track)*8.);
  vec3 col=deep*.83+primary*glow*.18+secondary*.12*exp(-length(q)*2.3);
  float spread=.025+.18*max(0.,q.x);
  float ratio=track/spread;
  vec3 rainbow=.55+.45*cos(2.8*ratio+vec3(0.,2.,4.));
  col+=mix(primary,rainbow,smoothstep(-.12,.31,q.x))*exp(-ratio*ratio)*(.77+.38*music.x);
  col+=vec3(.7,.88,1.)*exp(-abs(track)*360.)*(.6+music.w);
  col+=primary*.48*exp(-abs(q.y+q.x*.6)*18.)+secondary*.51*exp(-abs(q.y-q.x*.3)*31.);
  col+=skyStars(ray.xy,1.7)*.34;
  col = jewel(col,ray,vec3(-1.74,.50+.23*sin(time*.37),-.9),.34,-.48);
  col = jewel(col,ray,vec3(1.42,-.81+.21*cos(time*.34),.16),.26,.6);
  return jewel(col,ray,vec3(0.,.08*sin(time*.47),0.),.89+.024*music.x,.30+.13*sin(time*.24));
}
`
