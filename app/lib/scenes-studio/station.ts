import { box, surface } from './geometry'

// A central pressure vessel, side docks and a pair of rotating panel trusses.
// The vehicle and all of its appendages use the same orbital transform.
const orbit = `
vec3 orbit(vec3 p){
  p.yz=turn(-.46+.18*sin(.18*time))*p.yz;
  p.xz=turn(.51+.21*sin(.21*time))*p.xz;
  p.xy=turn(.27+.08*cos(.17*time))*p.xy;
  return p*.803+vec3(-.51,-.21,-.19);
}
`
const modules = surface(36, 32, 17, orbit + `
vec3 form(vec2 t,float id){
  float u=t.x*TAU,v=2.*t.y-1.;
  float z=id<1.?1.17:id<3.?.69:id<5.?.44:id<7.?1.49:id<9.?.23:.43;
  float r=id<1.?.298:id<3.?.204:id<5.?.132:id<7.?.046:id<9.?.23:.024;
  float side=mod(id,2.)<1.?1.:-1.;
  float end=abs(v);
  r*=1.-.21*smoothstep(.61,.74,end)-.69*smoothstep(.91,1.,end);
  r*=1.+.08*step(.79,cos(v*18.));
  vec3 p=vec3(r*cos(u),r*sin(u),v*z);
  if(id>0.&&id<5.){
    p=p.zxy;
    p.x+=side*(id<3.?.57:1.28);
    p.z+=id<3.?.03:-.18;
  }else if(id>=5.&&id<7.){
    p=p.zxy;
    p.x+=side*1.21;
  }else if(id>=7.&&id<9.){
    p=p.xzy;
    p.y+=side*.29;
    p.z+=.35;
  }else if(id>=9.){
    p=p.xzy;
    p.x+=.14*side;
    p.y+=.34*(mod(floor(id*.5),2.)*2.-1.);
    p.z+=floor((id-9.)/4.)*1.21-.59;
  }
  return orbit(p);
}
`, `
vec3 finishModel(vec3 p,vec3 n,vec3 view,vec2 t,float id){
  vec3 key=normalize(vec3(-.51,.91,.31));
  float irradiance=sat(.28+.73*dot(key,n));
  float specular=pow(sat(dot(n,normalize(view+key))),24.);
  float edge=pow(1.-sat(dot(n,view)),3.);
  float v=abs(2.*t.y-1.);
  float joint=step(.85,cos(v*18.));
  vec2 panel=fract(t*vec2(22.,29.));
  float seam=step(.069,min(panel.x,panel.y));
  float hatch=step(.34,panel.x)*step(.67,panel.y);
  float foil=fbm2(t*vec2(133.,55.));
  vec3 metal=mix(vec3(.26,.31,.4),vec3(.91,.94,1.),.48*seam+.49*foil);
  if(v>.71)metal=mix(vec3(.21,.094,.026),vec3(.81,.41,.084),foil);
  metal=mix(metal,vec3(.071,.108,.173),joint);
  if(v>.91)metal=vec3(.033,.041,.068);
  vec3 c=metal*(vec3(.096,.16,.28)+vec3(1.23,1.19,1.12)*irradiance);
  c+=vec3(.89,.94,1.)*(1.22*specular+.28*edge);
  c+=vec3(.11,.83,1.91)*halo(v-.834,106.)*step(.26,panel.x);
  c+=mix(vec3(.42,.75,1.31),vec3(1.96,.81,.16),step(.5,fract(id*.511)))*hatch*step(.71,joint);
  if(id>=9.)c+=vec3(1.44,.026,.019)*smoothstep(.75,.99,v)*pow(sat(sin(3.7*time)),9.);
  return c;
}
`)

const wings = surface(1, 1, 6*16, box + orbit + `
vec3 form(vec2 t,float id){
  vec3 face=cube(t,id);
  float j=floor(id/6.);
  float side=mod(j,2.)*2.-1.,top=mod(floor(j*.5),2.)*2.-1.;
  float bank=floor(j*.25);
  vec3 p=face*vec3(.197,.731,.025);
  p.y+=top*.79;
  p.yz=turn(.25+.17*sin(.29*time+1.21*side))*p.yz;
  p.x+=side*(1.04+bank*.456);
  return orbit(p);
}
`, `
vec3 finishModel(vec3 p,vec3 n,vec3 view,vec2 t,float id){
  float face=mod(floor(id*.5),3.);
  vec2 d=min(t,1.-t);
  vec2 cell=fract(t*vec2(5.,17.));
  float grid=step(.069,min(cell.x,cell.y));
  float rim=step(min(d.x,3.6*d.y),.039);
  vec3 sea=vec3(.012,.027,.12);
  vec3 electric=mix(secondary,vec3(.121,.284,1.31),.74);
  float light=sat(dot(n,normalize(vec3(-.53,.82,.39))));
  float sheen=pow(.5+.5*sin(2.*p.y+p.x*1.31+time*.68),5.);
  vec3 cellColor=mix(sea,electric,.17+.33*sheen+light*.36);
  cellColor+=vec3(.059,.17,.29)*(.41+.59*sin(t.y*261.));
  vec3 c=mix(vec3(.48,.27,.09),cellColor,grid);
  c+=vec3(.52,.47,.27)*halo(d.y-.25,161.);
  c+=vec3(.38,.68,1.02)*sheen*pow(1.-sat(dot(n,view)),1.3);
  if(face>0.||rim>.51)c=vec3(.79,.57,.31)*(.44+.68*light);
  return c;
}
`)
export const station = [modules, wings]
