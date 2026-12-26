// The camera ray intersects luminous curtains, cloud layers and a moving water plane.
export const aurora = `
vec3 ribbons(vec3 r) {
  vec3 col = vec3(0.);
  for(int i=0;i<4;i++){
    float z = float(i);
    vec3 q = eye + r*((eye.z+2.+z*3.4)/max(.25,-r.z));
    float x = q.x*.44+time*(.065+z*.009)+z*1.39;
    float y = (q.y-.15)/(4.4+z*1.37);
    float fold = sin(.74*x+z)*.145 + .092*sin(x*1.76+z+sin(x*.68+time*.17));
    float filaments = vnoise(vec2(x*27.,time*.32))+vnoise(vec2(x*103.,z+time*.37))*.50;
    float floorY = .179+z*.047+fold*.77+.022*sin(x*4.+time*.13)+.019*filaments;
    float bend = x + (y-floorY)*(.5+.45*cos(x)) + .11*sin(x*.85+time*.35);
    float beam = vnoise(vec2(bend*9.,time*.24))*.7 + .29*vnoise(vec2(bend*48.,time*.35));
    float h = y-floorY;
    float curtain = smoothstep(-.046,.04,h)*exp(-max(0.,h)*3.6);
    float lip = exp(-abs(h)*43.)*(.22+.8*beam);
    float radiance = curtain*(.18+.57*beam+.29*filaments)+lip*.54+.15*exp(-abs(h)*6.);
    vec3 dye = mix(primary,secondary,smoothstep(-.085,.35,h+.08*sin(x+time*.16)+z*.021));
    dye = mix(dye,vec3(.75,1.,.9),.32*lip);
    col += radiance*dye*(.62+.38*sin(x*1.4+z))*(1.27-z*.22);
  }
  return col * (1.+music.x*.32+music.w*.12);
}
vec3 shade(vec3 ray,vec2 uv) {
  float level = uv.y*.82-.273;
  vec3 r = ray;
  r.y=level-.105;
  float ripples=0.;
  if(level<0.){
    float depth = sqrt(-level+.001);
    vec2 lake = vec2((uv.x-.5)*res.x/res.y*7./(.5+depth),depth*135.);
    ripples = fbm3(lake+vec2(time*.23,time*.8))-.48;
    ripples += .16*(vnoise(lake*vec2(4.,2.6)+time)-.5);
    r.y = -level-.10+(-level*1.15+.042)*ripples;
    r.x += ripples*.043;
  }
  vec3 col = deep*.76+vec3(.006,.016,.065)+secondary*.11*exp(-abs(level)*4.);
  col += ribbons(r);
  float light = exp(-abs(level)*12.);
  col += light*(.33*primary+.23*secondary)*(.52+.48*cos(ray.x*3.));
  if(level>=0.){
    float shore = .008+.12*pow(fbm3(vec2(ray.x*9.+eye.x*.4,41.)),1.6);
    float dark = 1.-smoothstep(shore-.002,shore+.001,level);
    col = mix(col,deep*.76+secondary*.049+light*.026,dark);
    col += skyStars(ray.xy,1.)*(1.-dark)*.67;
  }else{
    col *= (.60+ripples*.89)*exp(level*1.55);
    col += (primary*.52+vec3(.14))*smoothstep(.1,.41,ripples)*(.38+music.y);
    col += primary*.14*exp(level*360.);
  }
  return col;
}
`

export const caustics = `
// Two counter-propagating ripple fields focus light into the water.
float caustic(vec2 p, float t) {
  vec2 w = p;
  for(int i=0;i<3;i++){
    float f = 1.+float(i)*.38;
    w += .37*vec2(sin(w.y*f+t)+cos(w.x*.9-t),cos(w.x*f+t)+sin(w.y*1.12-t));
    w = mat2(.80,.60,-.60,.80)*w;
  }
  return abs(sin(w.x+w.y*.32)+.66*cos(w.y*1.55));
}
vec3 shade(vec3 ray,vec2 uv) {
  float t = time*.37;
  vec2 p = vec2((uv.x-focus.x)*res.x/res.y,uv.y-.84);
  float distanceToSun = length(p);
  float angle = atan(p.x,-p.y);
  float sun = exp(-distanceToSun*4.3);
  vec3 col = deep*.67+secondary*(.073+uv.y*.16)+primary*.23*uv.y;
  float up = ray.y+.28;
  vec3 ceiling = eye+ray*(1.38/max(up,.08));
  vec2 tile = ceiling.xz*2.4;
  float a=caustic(tile,t);
  float b=caustic(tile*1.17+vec2(2.,5.),-t*.82);
  float pattern = .78*exp(-a*11.)+.76*exp(-b*11.)+.35*exp(-a*b*4.);
  float visible = smoothstep(.13,.62,up);
  vec3 glint = mix(primary,vec3(.79,.98,1.),.57);
  col += (glint*pattern*(.44+sun*2.)+primary*exp(-a*2.)*.43)*visible;
  float shaft = fbm3(vec2(angle*11.+time*.11,11.3+t*.4));
  shaft = pow(shaft,2.) + .39*pow(vnoise(vec2(angle*68.+t*.7,t*.35)),4.);
  col += (primary+glint*.4)*shaft*exp(-distanceToSun*1.53)*1.43;
  col += (glint*sun*1.13 + vec3(1.)*exp(-distanceToSun*18.)*3.)*(1.+music.w*.31);
  // Undulating sandy floor viewed obliquely through the open water.
  if(ray.y<-.105){
    vec3 floorPos = eye+ray*(1.34/-ray.y);
    vec2 q = floorPos.xz*1.34;
    float wave = caustic(q+sin(q.yx*.46),t*.8);
    float mask = smoothstep(.1,.45,-ray.y);
    col = mix(col,deep*1.7+secondary*.2+primary*(.14+.73*exp(-wave*10.))*(.46+.54*fbm2(q*.83)),mask);
  }
  return col;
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

export const nebula = `
uniform highp sampler2D cloudMap;
float cloud(vec3 p){
  vec3 i=floor(p),f=fract(p);
  f=f*f*(3.-2.*f);
  vec2 cell=i.xy+vec2(37.,17.)*i.z;
  vec2 sub=f.xy*f.xy*(3.-2.*f.xy);
  vec2 pair=textureLod(cloudMap,(cell+sub+.5)/${TILE}.+.5,0.).rg;
  return mix(pair.x,pair.y,f.z);
}
vec3 shade(vec3 ray,vec2 uv){
  vec3 col=deep*.43+vec3(.013,.007,.026);
  vec3 light=vec3(.42,.18,-4.7);
  float trans=1.;
  float jitter=hash21(gl_FragCoord.xy)*.095;
  for(int i=0;i<9;i++){
    float d=3.2+float(i)*1.08+jitter;
    vec3 p=eye+ray*d;
    vec3 q=p*.53;
    q.y+=q.x*.45+.52*sin(q.x*1.48+q.z*.82+time*.082);
    q.z+=time*.071;
    float n=cloud(q*1.24);
    float wisps=cloud(q*3.77+n*1.87)*.33+cloud(q*10.1+n*2.44)*.14;
    float thickness=exp(-abs(q.y)*1.41);
    float grit=cloud(q*27.+n*3.+wisps*4.5);
    float density=max(.0,n+wisps+.11*grit-.637)*thickness*1.54;
    float heat=exp(-.52*length(light-p));
    vec3 dye=mix(primary,secondary,smoothstep(.24,.8,n+.15*sin(q.x*.83)));
    vec3 gas=dye*(.23+heat*5.1)+vec3(.96,.64,.51)*heat*heat*2.4;
    float dust=smoothstep(.29,.52,wisps+.11*grit)*smoothstep(.1,.85,thickness);
    gas *= 1.-.76*dust;
    col += trans*gas*density*(1.42+.38*music.y);
    trans*=exp(-density*(.68+wisps*3.3));
  }
  vec2 p = (uv-focus)*vec2(res.x/res.y,1.);
  col += vec3(.90,.78,1.)*exp(-length(p)*18.)*(.69+music.x*.46);
  col += primary*.14*exp(-abs(p.y+p.x*.29)*5.);
  col+=vec3(1.,.81,.68)*exp(-abs(p.y)*570.-abs(p.x)*13.)*.87;
  col += skyStars(ray.xy,1.4)*(.2+trans*.72);
  return col;
}
`
