// Project the foot and crown of each folded sheet at its own distance. The
// reflected ray uses the same curtains, snow lines and camera as the sky.
export const aurora = `
vec3 lights(vec2 dir, vec3 origin) {
  vec3 light=vec3(0.);
  float wave=time*.118;
  for(int i=0;i<3;i++){
    float k=float(i);
    float z=origin.z+2.+k*6.6;
    float x=dir.x+origin.x/z;
    float angle=x*(4.3+1.4*k)+k*2.7+wave*.54;
    float fold=angle+.83*sin(angle*1.37+wave*.53)+.19*sin(angle*2.73-wave*.44);
    float arc=.58+.27*sin(fold+.48*sin(fold*1.71))+.115*sin(fold*2.2-wave*.72);
    float depth=z*(.55+arc*1.46);
    float u=(dir.x*z+origin.x)*(.85-.11*k);
    float h=dir.y-(2.83+.73*k-origin.y)/depth;
    float lean=u-dir.y*(u*.73+.42+.26*cos(u*2.2+wave));
    float w=lean+wave*.56+.19*sin(lean*2.1-wave*.44)+.046*sin(lean*4.+wave);
    float silk=vnoise(vec2(w*7.6,3.62*k+wave*1.15));
    float fine=vnoise(vec2(w*46.+1.5*silk,wave+k*8.7));
    h+=.008*silk+.005*sin(w*5.7+wave*1.9)+.0025*fine;
    float t=max(0.,h)*(.91+.31*k);
    float ridge=smoothstep(-.009,.019,h);
    float bloom=exp(-abs(h)*14.);
    float thread=exp(-abs(h)*109.);
    float shaft=.24+.72*silk+.37*fine*fine+.15*pow(fine,8.);
    float beams=ridge*exp(-t*(8.4-2.7*silk))*shaft;
    float energy=.5+.49*sin(fold*1.73+wave*.67+k+.71*silk);
    vec3 mint=mix(primary,vec3(.003,1.,.30),.51);
    vec3 violet=mix(secondary,vec3(.52,.11,1.),.47);
    vec3 hue=mix(mint,violet,smoothstep(.0,.192,t+.026*k-.031*silk));
    vec3 base=mix(mint,vec3(.46,1.,.84),.19);
    vec3 radiance=hue*(beams*2.14+bloom*.22)+base*(thread*.71+bloom*.29)*(.34+.92*shaft);
    radiance+=violet*pow(shaft,2.)*exp(-abs(h-.13)*17.)*.22;
    light+=radiance*(.31+.95*energy)*(1.21-.37*k);
  }
  return light*(.80+.23*music.x+.12*music.w);
}

// Angular peaks and diagonal ravines in separate ranges. Mist fills the pass.
vec3 fjord(vec3 sky,vec2 dir,vec3 origin){
  if(dir.y>.32)return sky;
  vec3 ice=mix(primary,vec3(.51,.74,1.),.72);
  vec3 blue=mix(secondary,vec3(.09,.34,.62),.65);
  for(int i=0;i<3;i++){
    float k=float(i);
    float d=30.-10.25*k+origin.z-5.;
    float x=dir.x+origin.x/d;
    float gate=abs(x-.124-.083*k);
    float ridge=fbm3(vec2(x*6.4,47.+k*13.87));
    float peak=1.-abs(2.*vnoise(vec2(x*10.4+ridge,2.+k*4.27))-1.);
    float tooth=fbm3(vec2(x*47.,32.+k));
    float edge=.021+.036*ridge+.039*peak+.029*tooth+.005*vnoise(vec2(x*370.,k));
    float offset=abs(x-(.446+.086*k));
    float spur=abs(x-(-.31-.156*k));
    edge+=max(.0,.134-offset*.72)+max(.0,.096-spur*.48);
    edge*=smoothstep(.01,.24+.10*k,gate)*(.77+.16*k)+.23;
    float alt=dir.y+origin.y/d;
    float delta=edge-alt;
    float mask=smoothstep(-.0015,.0015,delta);
    if(mask<=.0)continue;
    float rock=fbm3(vec2((x+.53*alt+.047*ridge)*91.,alt*21.+k));
    float crag=fbm2(vec2(x*151.,alt*54.+rock*4.));
    float chute=rock*.72+crag*.28;
    float snow=smoothstep(.064,.154,alt+.153*(chute-.47))*smoothstep(.39,.63,chute);
    float haze=exp(-max(.0,alt)*26.);
    vec3 stone=mix(deep*.46,blue*.24,.28)+blue*(.09+.27*rock)*pow(chute,2.);
    stone+=ice*(.16+.67*crag)*snow+.13*ice*exp(-delta*290.);
    stone+=ice*(.106+.37*haze)*max(.06,1.04-k*.48);
    stone*=.9+.18*sin(x*6.+time*.19+k)+.18*music.y;
    sky=mix(sky,stone*(1.16-.32*k),mask);
  }
  return sky;
}
// Forests on the two nearest banks move independently of the ridges.
float trees(vec2 p, float k){
  float id=floor(p.x);
  float r=hash21(vec2(id,k));
  float y=p.y/(.63+3.9*r*r);
  float taper=1.-clamp(y,.0,1.);
  float branch=.67+.48*fract(7.6*y+r)+.13*sin(y*67.);
  float dx=abs(fract(p.x)-.5+.38*(hash21(vec2(id,17.))-.5));
  return (1.-smoothstep(.26,.46,dx/max(.04,branch*taper)))*(1.-smoothstep(.96,1.,y));
}
vec3 shore(vec3 col,vec2 view,float ripple){
  for(int i=0;i<2;i++){
    float k=float(i);
    float dist=eye.z+3.-3.2*k;
    float line=view.y*dist+eye.y+.012*sin(eye.x+view.x*34.);
    float blur=smoothstep(.0,.21,-line);
    float x=eye.x+dist*(view.x+blur*ripple*.081);
    float side=i==0?x:-x;
    float width=side-(i==0?3.45:1.74);
    if(width<-.05)continue;
    float noise=fbm2(vec2(x*2.3,k*4.1));
    float ground=smoothstep(-.05,1.65,width)*(.31+.43*noise)+.04*width;
    float station=abs(line+blur*ripple*.43);
    float elevation=station-ground;
    float f=trees(vec2(x,elevation)*8.4,k);
    float b=trees(vec2(x+.17,elevation-.072)*14.1,k+6.);
    float silhouette=max(max(f,b)*smoothstep(.04,.54,width),1.-smoothstep(-.02,.017,elevation));
    vec3 pine=vec3(.001,.007,.016)+vec3(.014,.042,.063)*(1.-f)*(.44+.84*noise)*smoothstep(-.14,.2,elevation);
    pine+=vec3(.08,.21,.31)*exp(-station*144.)*noise;
    float damp=(1.-.37*blur)*smoothstep(-.02,.015,width);
    col=mix(col,pine,silhouette*damp);
  }
  return col;
}
vec3 shade(vec3 ray,vec2 uv){
  vec2 dir=ray.xy/max(.2,-ray.z);
  vec2 view=dir;
  vec3 origin=eye;
  float ripple=0., wave=0.;
  bool water=dir.y<0.;
  if(water){
    float distanceToWater=eye.y/max(.001,-dir.y);
    vec2 lake=eye.xz+vec2(dir.x,-1.)*distanceToWater;
    float t=time*.43;
    float swell=fbm3(lake*vec2(.86,3.9)+vec2(-t*.3,t));
    wave=fbm3(lake*vec2(3.9,17.8)+vec2(t*.24,-t*1.39)+swell*3.6);
    float farWater=smoothstep(.015,.142,-dir.y);
    wave=mix(.49,wave,farWater);
    ripple=((swell-.5)*.74+(wave-.5)*.68)*farWater;
    vec2 slope=vec2(wave-.5,ripple)*(.045+.88*abs(dir.y));
    dir=vec2(dir.x,abs(dir.y))+slope*vec2(.46,1.);
    dir.y=max(.0001,dir.y);
    origin.y=-eye.y;
  }
  vec3 midnight=deep*.36+vec3(.001,.01,.047);
  float fog=exp(-dir.y*10.);
  float band=fbm3(dir*vec2(3.,7.4)+vec2(0.,31.));
  vec3 sky=midnight+secondary*(.069+.125*band)+mix(primary,vec3(.41,.62,1.),.7)*fog*(.58+.48*band);
  sky+=lights(dir,origin);
  if(!water){
    // Brief distant meteors traverse the sky between swells.
    float t=fract(time*.066+.326);
    vec2 st=dir-vec2(.46-1.74*t,.49-1.02*t);
    float flight=exp(-abs(st.y-.59*st.x)*860.)*exp(-abs(st.x)*21.)*smoothstep(-.002,.001,st.x);
    sky+=vec3(.7,.87,1.)*flight*2.4*smoothstep(.0,.052,t)*(1.-smoothstep(.15,.29,t));
    sky+=vec3(.77,.89,1.)*(skyStars(dir,.57)*1.52+skyStars(dir,1.51)*.92);
  }
  vec3 col=fjord(sky,dir,origin);
  if(water){
    float glint=smoothstep(.55,.84,wave);
    float haze=exp(-dir.y*23.);
    col=col*(.76+ripple*.76+glint*.32)*(.47+.53*exp(-dir.y*3.));
    col+=mix(primary,vec3(.32,.76,1.),.49)*(glint*.19*(.68+music.y*.49)+.053+haze*.16);
    col+=vec3(.054,.135,.22)*exp(-dir.y*290.);
  }
  col+=vec3(.06,.17,.24)*exp(-abs(view.y)*67.)*(.74+.26*sin(dir.x*14.+time*.31));
  return shore(col,view,ripple);
}
`

// Pack neighboring depth slices in RG. A single filtered lookup replaces eight hashes
// per noise sample. The second channel must wrap in both directions at tile edges.
const TILE = 512
function cloudTile() {
  const bytes = new Uint8Array(TILE * TILE * 2)
  const f = Math.fround
  const fract = (n: number) => f(n - Math.floor(n))
  // Match hash21 on the centered lattice so the same large cloud formations remain.
  for (let y = 0; y < TILE; y++) {
    const b = fract(f((y - TILE / 2) * f(.1031)))
    for (let x = 0; x < TILE; x++) {
      const a = fract(f((x - TILE / 2) * f(.1031)))
      const d = f(f(f(a * f(b + f(33.33))) + f(b * f(a + f(33.33)))) + f(a * f(a + f(33.33))))
      const value = fract(f(f(f(a + d) + f(b + d)) * f(a + d)))
      bytes[2 * (y * TILE + x)] = Math.round(value * 255)
    }
  }
  for (let y = 0; y < TILE; y++) {
    const row = (y + 17) % TILE
    for (let x = 0; x < TILE; x++) {
      bytes[2 * (y * TILE + x) + 1] = bytes[2 * (row * TILE + (x + 37) % TILE)]!
    }
  }
  return bytes
}

let tile: ReturnType<typeof cloudTile> | undefined
export function cloudTexture(gl: WebGL2RenderingContext) {
  const texture = gl.createTexture()
  if (!texture) return null
  gl.activeTexture(gl.TEXTURE3)
  gl.bindTexture(gl.TEXTURE_2D, texture)
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR)
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.RG8, TILE, TILE, 0, gl.RG, gl.UNSIGNED_BYTE, tile ??= cloudTile())
  gl.activeTexture(gl.TEXTURE0)
  return texture
}

// Thin slices through a continuously warped gas shell. The nearest dust crosses
// the light source much faster than the distant wall as the camera moves.
export const nebula = `
uniform highp sampler2D cloudMap;
float cloud(vec3 p){
  vec3 i=floor(p),f=fract(p);
  f=f*f*(3.-2.*f);
  vec2 cell=i.xy+vec2(37.,17.)*i.z;
  vec2 pair=textureLod(cloudMap,(cell+f.xy+.5)/${TILE}.+.5,0.).rg;
  return mix(pair.x,pair.y,f.z);
}

float starlight(vec2 p,float size){
  p/=size;
  float d=length(p);
  float core=8./(1.+d*d*150000.)+1.76*exp(-d*43.);
  vec2 q=abs(p);
  float flare=exp(-min(q.x,q.y)*860.-d*16.)*1.63;
  float glint=exp(-abs(q.x-q.y)*780.-d*38.);
  return core+flare+glint+.38*exp(-d*12.);
}
vec3 nursery(vec2 p) {
  vec3 white=vec3(.85,.94,1.);
  vec3 sapphire=mix(primary,vec3(.08,.48,1.),.63);
  vec3 c=sapphire*exp(-length(p)*5.7)*.95;
  c+=white*starlight(p,1.22)*(1.+music.w*.21);
  c+=mix(secondary,vec3(1.,.68,.42),.81)*starlight(p-vec2(-.107,.049),.43);
  c+=white*(starlight(p-vec2(.056,.071),.26)+starlight(p-vec2(.095,-.019),.39));
  c+=sapphire*starlight(p-vec2(-.348,-.15),.57);
  return c;
}

vec3 shade(vec3 ray,vec2 uv){
  vec3 axis=ray/max(.2,-ray.z);
  vec2 hub=(eye+axis*(eye.z+3.)).xy*.15;
  vec3 ivory=vec3(1.,.54,.19);
  vec3 cold=mix(primary,vec3(.014,.37,1.),.74);
  vec3 ember=mix(secondary,vec3(1.,.14,.021),.54);
  vec3 col=vec3(0.);
  float through=1.;
  float clock=time*.051;
  for(int i=0;i<6;i++){
    float k=float(i);
    // Planes are stationary in world space. Warp the noise around the open cavity.
    float z=1.95-1.68*k;
    vec2 p=(eye+axis*(eye.z-z)).xy;
    vec2 v=p/(5.-z);
    v.y+=.10*v.x;
    float theta=1.16*exp(-length(v)*3.4)+clock*.14+k*.22;
    mat2 turn=mat2(cos(theta),sin(theta),-sin(theta),cos(theta));
    vec2 a=turn*v;
    vec3 q=vec3(a*vec2(3.8,5.4),k*3.72+clock*.53);
    float plume=cloud(q+vec3(clock*.16,1.7,3.));
    float eddy=cloud(q*2.41+vec3(-.3,clock*.35,plume*1.6));
    q.xy+=vec2(eddy,plume)*.44;
    float fine=cloud(q*5.9+plume*.65);
    float grain=cloud(q*13.9+eddy*1.6);
    float grit=cloud(q*32.1+fine*.5);
    float dust=cloud(q*78.2);
    float turbulence=.31*(plume-.5)+.146*(eddy-.5)+.073*(fine-.5)+.035*(grain-.5)+.014*(grit-.5)+.006*(dust-.5);
    float r=length(a*vec2(.76,1.06));
    float wall=r+.052*sin(9.*a.x-1.27*k+clock)+turbulence-(.357-.041*k);
    float arc=.5+.5*cos(5.7*a.x+6.7*a.y+k*3.2+plume*4.);
    float density=smoothstep(-.035,.117,wall)*smoothstep(.13,.67,plume*.68+eddy*.32)*(.28+.82*arc);
    float edge=exp(-abs(wall)*39.);
    float plumeLight=exp(-abs(wall+.021)*12.)*(.29+.76*fine);
    float heat=smoothstep(.27,.74,.5+v.x*.8+.26*sin(k*2.28+clock*.32+1.8)+.23*(plume+arc-1.));
    vec3 pigment=mix(cold,ember,heat);
    vec3 ion=mix(primary,secondary,.3+.68*plume);
    vec3 lining=mix(cold*1.45+vec3(.02,.64,.62),ivory*1.94,heat);
    float reef=1.-smoothstep(.51,.81,eddy*.5+fine*.31+grit*.19);
    vec3 gas=pigment*(plumeLight*.8+edge*.31)+ion*(.18+.56*arc)*plumeLight;
    gas+=lining*edge*(.18+.75*reef)*(.28+.88*grain+.39*grit);
    gas+=ion*density*(.08+.44*plumeLight)*(.19+.74*reef);
    float falloff=.65+.35*exp(-2.*length(v));
    col+=through*gas*falloff*(.39+.077*k)*(.83+music.y*.26);
    // Knots at the front of a filament absorb its backlight.
    float knot=smoothstep(.45,.74,.38*plume+.31*eddy+.19*fine+.085*grain+.035*grit);
    through*=exp(-density*(2.6+2.1*knot)-knot*smoothstep(-.04,.067,wall)*.86);
  }
  col*=.54+.68*smoothstep(.08,1.3,max(max(col.r,col.b),col.g));
  col+=deep*.37+through*(nursery(hub)+cold*.058);
  col+=vec3(.96,.74,.56)*starlight(hub+vec2(.47,-.19),.61);
  col+=vec3(.62,.85,1.)*starlight(hub-vec2(.245,-.28),.71);
  vec2 band=ray.xy*vec2(3.1,6.4);
  band.y+=ray.x*2.7;
  float trail=cloud(vec3(band,27.));
  float embers=cloud(vec3(band*3.8,68.))*.5+cloud(vec3(band*12.5,15.))*.25;
  float veil=smoothstep(.4,1.14,trail+embers)*exp(-abs(band.y+.4)*1.7);
  col+=mix(primary,cold,.46)*veil*.21+vec3(1.,.81,.65)*veil*skyStars(ray.xy,2.84)*3.2;
  col+=mix(cold,vec3(1.),.68)*(skyStars(ray.xy,.59)*1.27+skyStars(ray.xy,1.83)*.87)*(.43+.61*through);
  return col;
}
`
