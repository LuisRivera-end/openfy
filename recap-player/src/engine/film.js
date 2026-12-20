import gsap from 'gsap'

export function createFilm(V, D, schedule, resolveImage, english = false) {
const trLabel=(es,en)=>english?en:es
const stamp=(iso,style='short')=>new Date(iso+'T12:00Z').toLocaleDateString(english?'en-US':'es-MX',{day:'numeric',month:style,timeZone:'UTC'})
const range=stamp(D.from).toUpperCase()+' — '+stamp(D.to).toUpperCase()
const year=D.periodId.slice(0,4)
function pair(raw){
  const words=raw.trim().toUpperCase().split(/\s+/)
  if(words.length===1)return ['',words[0]]
  const pivot=Math.floor(words.length/2)
  return [words.slice(0,pivot).join(' '),words.slice(pivot).join(' ')]
}
let still=false

// Openfy • Side A. All geometry, typography and transitions are rendered at the requested timestamp.
const W=1080,H=1920
let c=V.getContext('2d',{alpha:false})
const {PI,sin,cos,abs,sqrt,exp,pow,floor,min,max}=Math,TAU=2*PI
const ink='#10100f',pitch='#070709',ivory='#fff9e9',lime='#d0ff36',red='#ff4d23',pink='#ffb9da',iris='#afa8ff',blue='#2936dc'
const {totals:T,top:B,habits:HAB}=D
const mins=ms=>Math.round(ms/60000),mm=o=>fmt(mins(o.listenedMs))
const names=B.artists.map(x=>x.name),songs=B.tracks.map(x=>x.title),albums=B.albums.map(x=>x.name)
const A=B.artists[0],S=B.tracks[0],G=B.genres[0],L=B.albums[0]
const genrePercent=100*(G?.listenedMs||0)/Math.max(1,T.listenedMs)
const songName=pair(S?.title||''),artistName=pair(A?.name||'')
const played=[...(D.soundtrack?.length?D.soundtrack:B.tracks)].sort((a,b)=>b.plays-a.plays)
const tied=played.length>1&&played[0].plays===played[1].plays
const artistCount=D.artistTracks
const hour=HAB.favoriteHour??0
const secondHour=HAB.hours.map((v,i)=>({v,i})).filter(o=>o.i!==hour).sort((a,b)=>b.v-a.v)[0]?.i??0
const span=Math.round((Date.parse(D.to)-Date.parse(D.from))/86400000)+1
const rankMins=B.tracks.map(x=>mins(x.listenedMs)),discMins=B.albums.map(x=>mins(x.listenedMs))
const sleeves=[],novel=[];let musicTime=0
const gap=HAB.hours[hour]-HAB.hours[secondHour]
const chartDays=english?['SUNDAY','MONDAY','TUESDAY','WEDNESDAY','THURSDAY','FRIDAY','SATURDAY']:['DOMINGO','LUNES','MARTES','MIÉRCOLES','JUEVES','VIERNES','SÁBADO']

const art=[],portrait=[],palette=[lime,iris,red,pink,ivory]
const out=gsap.parseEase('power3.out'),swing=gsap.parseEase('power2.inOut'),soft=gsap.parseEase('sine.inOut'),spring=gsap.parseEase('back.out(1.32)')
const cut=x=>min(1,max(0,x)),lerp=(x,y,a)=>x+(y-x)*a,ramp=(t,a,b,fn=out)=>fn(cut((t-a)/(b-a)))
const two=n=>('0'+n).slice(-2),fmt=n=>Math.round(n).toLocaleString('en-US')
const stage=(w,h=w)=>Object.assign(document.createElement('canvas'),{width:w,height:h})
let grain,record
let seed=260126
const rnd=()=>((seed=Math.imul(1664525,seed)+1013904223>>>0)/4294967296)
function box(x,y,w,h,f){c.fillStyle=f;c.fillRect(x,y,w,h)}
function clear(f){box(-3,-3,W+6,H+6,f)}
function scoped(fn){c.save();fn();c.restore()}
function tr(x,y,r,sx,sy,fn){if(abs(sx)<.0001||abs(sy)<.0001)return;scoped(()=>{c.translate(x,y);c.rotate(r);c.scale(sx,sy);fn()})}
function crop(x,y,w,h,fn){if(w<=0||h<=0)return;scoped(()=>{c.beginPath();c.rect(x,y,w,h);c.clip();fn()})}
function fade(a,fn){if(a<=.001)return;scoped(()=>{c.globalAlpha*=cut(a);fn()})}
function path(f,stroke=0){c.lineWidth=stroke||1;if(stroke){c.strokeStyle=f;c.stroke()}else{c.fillStyle=f;c.fill()}}
function oval(x,y,rx,ry,f,stroke=0,r=0,a=0,b=TAU){if(rx<=0||ry<=0||a===b)return;c.beginPath();c.ellipse(x,y,rx,ry,r,a,b);path(f,stroke)}
function dot(x,y,r,f,l=0){oval(x,y,r,r,f,l)}
function rule(x,y,X,Y,f,l=2){c.beginPath();c.moveTo(x,y);c.lineTo(X,Y);path(f,l)}
function grad(x,y,X,Y,list){const g=c.createLinearGradient(x,y,X,Y);list.forEach((k,i)=>g.addColorStop(i/(list.length-1),k));return g}
function img(source,x,y,w,h=w){if(source&&w>0&&h>0)c.drawImage(source,x,y,w,h)}
function square(source,x,y,size,angle=0){tr(x,y,angle,1,1,()=>img(source,-size/2,-size/2,size))}
function diskImg(source,x,y,r,spin=0){if(r<=0)return;scoped(()=>{c.beginPath();c.arc(x,y,r,0,TAU);c.clip();square(source,x,y,2.02*r,spin)})}
function useFont(font,sp){c.font=font;c.letterSpacing=sp+'px';c.textAlign='left';c.textBaseline='alphabetic';c.fontKerning='normal'}
function text(s,x,y,sz,col=ink,anchor='left',wt=700,space=-.044,maxW=1000,face='Inter'){
  scoped(()=>{useFont(wt+' '+sz+'px '+face,sz*space);c.textAlign=anchor;c.fillStyle=col;c.fillText(s,x,y,maxW)})
}
// Optical bounds: the requested rectangle describes visible ink, not the em box.
const typeCache=new Map()
function type(s,x,y,w,h,col=ink,face='Impact',spacing=-5,stroke=0){
  if(!String(s).trim()||w<=0||h<=0)return
  const key=s+face+spacing
  scoped(()=>{useFont(face==='italic'?'italic 260px Georgia, serif':face==='bold'?'900 260px Rubik':'260px '+(face==='Impact'?'Impact, Anton, Rubik':face),spacing)
    if(!typeCache.has(key))typeCache.set(key,c.measureText(s))
    const m=typeCache.get(key)
    c.translate(x,y);c.scale(w/(m.actualBoundingBoxLeft+m.actualBoundingBoxRight),h/(m.actualBoundingBoxAscent+m.actualBoundingBoxDescent))
    if(stroke){c.lineWidth=stroke;c.strokeStyle=col;c.strokeText(s,m.actualBoundingBoxLeft,m.actualBoundingBoxAscent)}
    else {c.fillStyle=col;c.fillText(s,m.actualBoundingBoxLeft,m.actualBoundingBoxAscent)}
  })
}
function reveal(s,x,y,w,h,col,p,face='Impact',sp=-5){
  crop(x-6,y-5,w+12,h+10,()=>type(s,x,y+(1-p)*(h+18),w,h,col,face,sp))
}
function tab(s,x,y,z,f,align='left'){text(s,x,y,z,f,align,600,.018,960,'Cascadia Mono,Consolas')}
function emblem(x,y,r,f,b,angle=0){tr(x,y,angle,r,r,()=>{
  dot(0,0,1,f);dot(0,0,.587,b,.116);dot(0,0,.187,b)
  c.lineCap='round';rule(.31,-.61,.31,.1,f,.21)
})}
function folio(id,f,b,t){
  emblem(76,82,27,f,b,t*1.8)
  const pos=schedule.findIndex(x=>x.slot===id),playing=schedule[pos]
  if(!playing)return
  if(!still){
  const center=609

  const titleSize=playing.title.length>15?34:37
  scoped(()=>{
    useFont('700 '+titleSize+'px Inter',-1)
    const tw=min(405,c.measureText(playing.title).width)
    const x=center-(tw+67)/2
    for(let j=0;j<5;j++){
      const h=9+22*abs(sin(musicTime*6+j*1.8))
      box(x+j*10,80-h/2,6,h,f)
    }
    text(playing.title,x+63,93,titleSize,f,'left',700,-.033,405)
  })
  const progress=cut((musicTime-playing.start)/playing.duration)
  fade(.23,()=>rule(53,132,1027,132,f,2))
  rule(53,132,53+974*progress,132,f,3)
  }else rule(53,132,1027,132,f,2)
  text('Openfy',118,99,53,f,'left',800,-.044,260,'Rubik')
  text(two(pos+1)+' / '+two(schedule.length),1026,96,35,f,'right',700,-.036)
}
function mark(x,y,r,f,sw=12,n=12,rot=0){
  tr(x,y,rot,1,1,()=>{for(let i=0;i<n;i++){c.rotate(TAU/n);rule(0,0,r,0,f,sw)}})
}
function ovalPen(x,y,rx,ry,ang,t,f=red,weight=8,start=.25,d=1.085){
  if(t<=0)return
  tr(x,y,ang,1,1,()=>{
    const pts=[]
    for(let i=0;i<=Math.ceil(190*t);i++){
      const a=TAU*(start+d*i/190),g=.995+.007*sin(5*a)+.003*sin(11*a)+.004*sin(7.51*a)
      pts.push([rx*(g*cos(a)+.035*(i/190-.5)),ry*(g*sin(a)+.23*(i/190-.5)),weight*(.9+.3*sin(2*a+4)+.12*sin(19*a)+.08*cos(34*a))*min(1,(i+3)/13)])
    }
    c.lineCap='round'
    for(let i=1;i<pts.length;i++){const a=pts[i-1],b=pts[i];rule(a[0],a[1],b[0],b[1],f,b[2])}
  })
}
function rings(x,y,rx,ry,angle,col,bg,amount=8,progress=1){
  tr(x,y,angle,1,1,()=>{for(let j=0;j<amount;j++){
    const f=1-j*.72/amount
    oval(0,0,rx*f,ry*f,col,0,0,0,TAU*cut(progress*1.45-.42*j/amount))
    oval(0,0,rx*(f-.045),ry*(f-.045),bg,2.5)
  }oval(0,0,rx*.278,ry*.278,bg)})
}
function recordAsset(){
  const a=stage(1440),old=c;c=a.getContext('2d')
  dot(720,720,718,'#050507');dot(720,720,716,'#373534',3)
  const grad=c.createConicGradient(.2,720,720)
  for(let j=0;j<=16;j++)grad.addColorStop(j/16,['#09090b','#1c1c20','#111115','#080809','#0d0c0f','#37343a','#1c1d21','#080809'][j%8])
  dot(720,720,706,grad)
  for(let j=243;j<695;j+=2.65){
    dot(720,720,j,'rgba(0,0,0,'+(.26+rnd()*.52)+')',1.4)
    if(j%103<5||j%49<1.5)dot(720,720,j,'#00000095',4)
  }
  dot(720,720,696,'#999999',1);dot(720,720,241,'#070708')
  dot(720,720,230,'#aaa8',2);dot(720,720,221,'#000')
  c=old;return a
}
function disc(x,y,r,rot,label=lime,cover=null){
  if(r<1)return
  tr(x,y,0,r/720,r/720,()=>{
    square(record,0,0,1440,.16*sin(rot*1.5)+.08*rot)
    tr(0,0,rot,1,1,()=>{
      if(cover)diskImg(cover,0,0,219)
      else{dot(0,0,219,label);emblem(0,-119,42,ink,label);text('Openfy',0,143,49,ink,'center',800,-.045,255,'Rubik')
      tab('33 ⅓',-124,10,23,ink,'center');tab('ST',124,10,23,ink,'center')}
      dot(0,0,72,'#07070950',3);dot(0,0,26,ivory);dot(0,0,21,ink)
    })
  })
}
// Orthographic projection of a stack of grooved discs. Depth is measured along the local spindle.
function stack(x,y,r,elev,roll,clock,num,dist,colors,mode=0){
  tr(x,y,roll,1,1,()=>{
    const cs=cos(elev),sn=sin(elev)
    for(let j=num-1;j>=0;j--){
      const z=(j-(num-1)/2)*dist,dz=z*cs,dr=r*(1-.00015*z)
      const dx=sin(j*.81+clock*2)*r*.08
      tr(dx,dz,0,1,sn,()=>{
        dot(0,11,dr+4,ink);dot(0,9,dr,colors[j%colors.length],5)
        if(!j||mode===1)disc(0,0,dr,clock*1.45+j,colors[j%colors.length])
        else{dot(0,0,dr,ink);dot(0,0,dr*.981,colors[j%colors.length],8)
          for(let k=0;k<6;k++)dot(0,0,dr*(.86-.101*k),colors[j%colors.length]+'92',2.7)
          dot(0,0,dr*.33,colors[j%colors.length]);dot(0,0,dr*.04,ink)
        }
      })
    }
  })
}
const master=gsap.timeline({paused:true,defaults:{ease:'power3.out'}})
const scene=Array.from({length:14},(_,i)=>{
  const a={id:i,t:-.5,in:0,late:0,write:0,gate:0,drift:0,exit:0,items:Array.from({length:8},()=>({p:0}))},at=4*i,len=i===13?6:4
  const line=gsap.timeline({defaults:{ease:'power3.out'}})
  line.to(a,{t:len,duration:len+.5,ease:'none'},0)
      .to(a,{gate:1,duration:.65,ease:'power2.inOut'},.12)
      .to(a,{in:1,duration:.85},.27)
      .to(a,{late:1,duration:.78},.74)
      .to(a,{write:1,duration:.76,ease:'power1.inOut'},1.13)
      .to(a,{drift:1,duration:len+.5,ease:'none'},0)
      .to(a.items,{p:1,duration:.64,stagger:{each:.093,from:'start'}},.48)
      .to(a,{exit:1,duration:.43,ease:'power3.in'},len+.07)
  master.addLabel('s'+two(i+1),at).add(line,at)
  return a
})
function timeline(t){master.time(.5+t,false)}
async function ready(){
  const batch=async (rows,profile=false)=>Promise.all(rows.map(async (row,j)=>{
    const url=row.artwork
    if(url&&(!profile||![...B.tracks,...B.albums].some(r=>r.artwork===url))){
      try{return await resolveImage(url)}catch{}
    }
    const canvas=stage(480),ctx=canvas.getContext('2d')
    ctx.fillStyle=palette[j%5];ctx.fillRect(0,0,480,480)
    ctx.fillStyle=ink;ctx.textAlign='center';ctx.font='800 184px Rubik'
    ctx.fillText((row.name||row.title||'♪').split(/\s+/).map(s=>s[0]).slice(0,2).join('').toUpperCase(),240,305,420)
    return canvas
  }))
  const imgs=await Promise.all([batch(B.tracks),batch(B.albums),batch(D.highlight?[D.highlight.track]:D.discoveries.topNew),batch(B.artists,true)])
  art.push(...imgs[0]);sleeves.push(...imgs[1]);novel.push(...imgs[2]);portrait.push(...imgs[3])
  // A single unavailable font in a native WebView must not block the first slide.
  const fonts=['700 40px Inter','500 40px Inter','900 48px Rubik','260px Anton']
  let timer
  try {
    await Promise.race([
      Promise.allSettled(fonts.map(async font=>document.fonts.load(font))),
      new Promise(resolve=>{timer=setTimeout(resolve,2500)}),
    ])
  } finally {clearTimeout(timer)}
  grain=stage(320);const g=grain.getContext('2d'),z=g.createImageData(320,320)
  for(let i=0;i<z.data.length;i+=4){z.data[i]=z.data[i+1]=z.data[i+2]=rnd()>.5?0:255;z.data[i+3]=rnd()*13}
  g.putImageData(z,0,0);grain=c.createPattern(grain,'repeat')
  record=recordAsset()

  return [document.fonts.status,gsap.version]
}
function intro(a){
  const {t,items,drift,exit}=a
  clear(ink)
  const unfold=ramp(t,-.25,1.45),spin=ramp(t,-.22,1.73,swing)
  // The spindle slips between the two rows of type.
  const height=680+32*sin(t*2)
  for(let j=0;j<4;j++){
    const p=.58+.42*ramp(t,-.46+.065*j,.45+j*.095)
    const num=year[j],x=40+251*j
    reveal(num,x,205,243,height,lime,p)
  }
  let sky=1080+130*(1-unfold)-45*drift
  const phi=-.24-.14*sin(t*1.6)-.7*(1-spin)+exit*.7
  tr(540,sky,0,1+exit*3,1+exit*3,()=>{
    stack(0,0,665-84*unfold,.33+.08*cos(t*1.15)+.55*(1-unfold),phi,t,7,66*unfold+sin(t*3)*9,[red,iris,lime,ivory])
    ovalPen(-20,40,746,181,phi-.29,ramp(t,.23,1.24),red,10,.04,.52)
  })
  tr(531,1550+144*(1-a.late),-.077+.025*sin(t*1.2),1,1,()=>{
    type(trLabel('Así sonó','Your sound'),-471,-148,942,260,ivory,'italic',-16)
    ovalPen(6,-15,509,167,-.071,a.write,lime,7,.55)
  })
  fade(a.late,()=>{text(T.activeDays+trLabel(' días con música',' listening days'),52,1833,53,ivory);tab(range,1027,1832,38,lime,'right')})
  folio(0,ivory,ink,t)
}
function waveMesh(t,y,scale,fg,bg,offset){
  // A ribbon of successive record cross sections, projected in depth.
  tr(540,y,-.18,scale,scale,()=>{
    for(let i=0;i<=67;i++){
      const u=i/67,theta=u*TAU*1.2+t*1.42+offset
      const z=cos(theta)*134,focal=1320/(1320+z)
      const X=(u-.5)*1630*focal,Y=sin(theta)*166*focal
      const rx=(.27+.19*cos(theta*1.14)) *410*focal,ry=365*focal,ang=-.87*sin(theta*.94)
      oval(X,Y,rx,ry,bg,0,ang);oval(X,Y,rx,ry,fg,i%6===0?7:4.5,ang)
    }
  })
}
function minutes(a){
  const {t,late,items}=a
  clear(lime)
  waveMesh(t,1341-87*a.in,1.02,ink,lime,.25)
  box(0,320,W,634,grad(0,763,0,954,[lime,lime,'#d0ff3600']))
  text(trLabel('Le diste play durante','You played music for'),50,276,73,ink)
  const progress=ramp(t,.01,1.65,gsap.parseEase('power2.out'))
  const n=fmt(mins(T.listenedMs)*progress)
  reveal(n,42,338,996,407,ink,ramp(t,-.22,.55))
  tr(525,860,-.07,.85+late*.15,.85+late*.15,()=>{
    box(-343,-71,686,139,ink);type(trLabel('minutos','minutes'),-292,-61,584,112,ivory,'italic',-13)
  })
  box(0,1610,W,310,lime)
  rule(52,1612,1028,1612,ink,3)
  const stats=[[fmt(T.plays),trLabel('reproducciones','plays')],[fmt(T.distinctTracks),trLabel('canciones','songs')],[fmt(T.distinctArtists),trLabel('artistas','artists')]]
  stats.forEach(([n,k],i)=>{const x=[50,476,806][i],p=ramp(t,.84+.12*i,1.5+i*.12)
    fade(p,()=>{text(n,x,1765+(1-p)*100,114,ink,'left',700,-.04,[397,298,236][i]);text(k,x,1832+(1-p)*100,40,ink,'left',500)})})
  folio(1,ink,lime,t)
}
function night(a){
  const {t,drift,late,items}=a
  clear(pitch)
  const side=1320-160*a.in+drift*89,center=612+drift*12
  square(art[0],540,center,side)
  box(0,832,W,349,grad(0,832,0,1170,['#07070900','#07070977',pitch]));box(0,1170,W,770,pitch)
  box(0,0,W,430,grad(0,0,0,430,['#051409cf','#0514097e','#05140900']))
  const R=side*.237,Y=center+side*.041
  for(let i=0;i<5;i++){
    const phase=((t+1.8)/2.5+i/5)%1
    fade((1-phase)*.76,()=>dot(540,Y,R+phase*403,ivory,1.4+1.4*(1-phase)))
  }
  tr(540,Y,-.19+.08*sin(t),1,1,()=>{
    ovalPen(0,0,R*1.74,R*.39,.02,a.write,lime,7,.54)
  })
  text(trLabel('Tu canción más escuchada','Your top song'),51,223,57,ivory)
  reveal(songName[0],44,1047,Math.min(994,153*songName[0].length),289,ivory,items[0].p)
  reveal(songName[1],43,songName[0]?1358:1098,994,songName[0]?318:533,ivory,items[1].p,'Impact',-1)
  tr(872,850,.16+.12*cos(t*1.3),late,late,()=>{
    const r=153
    for(let i=0;i<40;i++)tr(0,0,i*TAU/40,1,1,()=>{c.beginPath();c.moveTo(-15,-r+23);c.lineTo(0,-r);c.lineTo(15,-r+23);path(lime)})
    dot(0,0,r-17,lime);type(String(S.plays),-66,-82,132,121,ink);text(S.plays===1?trLabel('vez','play'):trLabel('veces','plays'),0,86,43,ink,'center')
  })
  rule(52,1742,1027,1742,ivory,2)
  text(S.artist,51,1846,76,ivory,'left',700,-.04,620);text(mm(S)+' min',1028,1841,56,ivory,'right',500)
  folio(2,ivory,ink,t)
}
function topTracks(a){
  const {t,items}=a
  clear(ivory);folio(3,ink,ivory,t)
  reveal(trLabel('TUS '+songs.length+' CANCIONES','TOP '+songs.length+' SONGS'),47,180,986,206,ink,a.in,'Impact',-1)
  ovalPen(330,287,82,133,.06,ramp(t,1.2,1.91),red,7,.66)
  for(let i=0;i<songs.length;i++){
    const p=items[i].p,y=442+234*i,first=!i
    tr(-1100*(1-(first?ramp(t,-.26,.19):p)),y,0,1,1,()=>{
      if(first)box(0,-9,W,244,ink)
      const col=first?ivory:ink
      if(i)rule(50,0,1030,0,ink,2)
      type(String(i+1),51,34,72,161,first?lime:ink)
      if(!first||t>=.48)square(art[i],241,117,166,first?.032*sin(t*1.3):0)
      const label=songs[i].split(' (')
      const sub=label[1]?' ('+label[1]:''
      const long=!!sub
      text(label[0],365,long?74:101,long?54:67,col,'left',700,-.057,long?655:669)
      if(long)text(sub.trim(),364,129,43,col,'left',500,-.036,604)
      text(B.tracks[i].artist,366,long?193:173,long?35:42,col,'left',500,-.041,486)
      text(rankMins[i]+' min',1027,long?193:173,42,first?lime:col,'right',700,-.048,157)
      if(!i)for(let j=0;j<28;j++){const h=4+23*abs(sin(j*.61+t*3)*cos(j*.33+t*3.2));box(368+j*10,218-h,6,h,lime)}
    })
  }
  const p=ramp(t,.82,1.41)
  tr(0,1629+(1-p)*300,0,1,1,()=>{
    box(0,0,W,300,ink)
    text(tied?trLabel('Empate en reproducciones','Tied for most plays'):trLabel('Más reproducciones','Most plays'),49,86,48,ivory,'left',500)
    text(played[0].title+(tied?'  +  '+played[1].title:''),43,216,87,lime,'left',700,-.059,715)
    tr(887,151,-.12,1,1,()=>{type(String(played[0].plays),-72,-91,146,115,ivory);text(tied?trLabel('cada una','each'):played[0].plays===1?trLabel('vez','play'):trLabel('veces','plays'),0,81,37,ivory,'center',500);ovalPen(0,-8,135,116,-.05,ramp(t,1.1,1.84),red,7)})
  })
}
// Photos are fixed editorial stills. Only the type, score and progress strip move.
function profileRect(j,x,y,w,h,anchor=.5,top=.5){
  const source=portrait[j],scale=max(w/source.width,h/source.height)
  const width=w/scale,height=h/scale
  c.drawImage(source,(source.width-width)*anchor,(source.height-height)*top,width,height,x,y,w,h)
}
function artist(a){
  const {t,items}=a
  const fire='#d73105'
  clear(fire)
  folio(4,ivory,fire,t)
  text(trLabel('Tu artista más escuchado','Your top artist'),50,232,61,ivory,'left',700,-.055,971)
  reveal(artistName[0]||trLabel('TOP','TOP'),43,288,657,280,ivory,items[0].p,'Impact',-3)
  tr(883,430,-.109,1,1,()=>{
    const q=ramp(t,-.13,1.04,spring)
    tr(0,0,0,q,q,()=>{
      box(-134,-119,268,238,lime)
      type(fmt(artistCount??A.plays),-103,-91,206,120,ink)
      text(artistCount==null?trLabel('reproducciones','plays'):artistCount===1?trLabel('canción','song'):trLabel('canciones','songs'),0,83,39,ink,'center',700,-.046,231)
    })
  })
  profileRect(0,0,598,W,846,.5)
  box(0,1444,W,490,ink)
  tr(540,1478,-.062,1,1,()=>{
    const progress=items[2].p
    crop(-511,-174,1022,366,()=>{
      const pos=-154+(1-progress)*359
      type(artistName[1],-490,pos,980,320,ink,'Impact',-3,9)
      type(artistName[1],-490,pos,980,320,ivory,'Impact',-3)
    })
  })
  ovalPen(551,1511,507,180,-.103+.006*sin(2*t),ramp(t,.88,1.71),lime,6,.08,.46)
  rule(50,1732,1028,1732,ivory,2)
  fade(a.late,()=>{
    text(mm(A)+' min',48,1854,82,lime)
    text(fmt(A.plays)+trLabel(' reproducciones',' plays'),1031,1845,48,ivory,'right',600)
  })
}
function topArtists(a){
  const {t,items}=a
  clear(ink);folio(5,ivory,ink,t)
  reveal(trLabel('TUS ARTISTAS','YOUR ARTISTS'),47,183,986,199,ivory,a.in)
  const tile=(j,x,y,w,h,pos)=>{
    if(!B.artists[j])return
    const hero=j===0
    const color=[lime,iris,pink,'#ff6b40',ivory][j]
    const q=items[j].p
    profileRect(j,x,y,w,h,pos)
    const n=hero?95:77
    tr(x+n/2+13,y+n/2+12,-.068,1,1,()=>{
      box(-n/2,-n/2,n,n,color)
      type(String(j+1),-n*.245,-n*.336,n*.49,n*.675,ink,'Impact',1)
    })
    const depth=hero?108:151
    box(x,y+h,w,depth,color)
    if(hero){
      text(names[j],x+19,y+h+80,71,ink,'left',700,-.057,603)
      text(mm(B.artists[j])+' min',x+w-23,y+h+77,56,ink,'right',700,-.042,353)
    }else{
      text(names[j],x+14,y+h+59,52,ink,'left',700,-.055,w-28)
      text(mm(B.artists[j])+' min',x+16,y+h+118,40,ink,'left',500)
      const r=B.artists[j].listenedMs/A.listenedMs
      box(x+w-194,y+h+99,174,11,ink+'3a')
      box(x+w-194,y+h+99,174*r*q,11,ink)
    }
  }
  tile(0,45,425,990,376,.5)
  tile(1,45,925,487,307,.25);tile(2,548,925,487,307,.24)
  tile(3,45,1399,487,307,.50);tile(4,548,1399,487,307,.35)
}
function album(a){
  const {t,drift,late}=a
  clear(pink)
  const y=838+19*sin(t*1.7)
  const spread=ramp(t,.03,1.33,gsap.parseEase('back.out(1.2)'))
  for(let i=0;i<15;i++){const r=540+i*48+45*drift;dot(540,y,r,'#fb7e9c',2)}
  text(trLabel('Tu disco más escuchado','Your top album'),51,260,67,ink)
  tr(540,y,-.19+.057*cos(t*1.44),1,1,()=>{
    disc(226*spread,-97*spread,407,t*1.9,lime)
    const s=735,left=-s*.49-83*spread
    tr(left,90*spread-s/2,.085-.07*drift,1,1,()=>{
      box(-8,9,s,s,ink);img(sleeves[0],0,0,s)
      box(0,0,15,s,grad(0,0,15,0,['#1a11136b','#fee9ba59','#100c1100']))

    })
  })
  reveal(L.name.toUpperCase(),44,1467,992,259,ink,a.items[2].p,'Impact',-1)
  text(L.subtitle,49,1841,69,ink,'left',700,-.04,620);text(mm(L)+' min',1030,1839,57,ink,'right',500)
  folio(6,ink,pink,t)
}
function topAlbums(a){
  const {t,items,late}=a
  clear(iris)
  folio(7,ink,iris,t)
  reveal(trLabel('TUS '+albums.length+' DISCOS','TOP '+albums.length+' ALBUMS'),47,191,987,228,ink,a.in)
  // Successive sleeves meet in a fan with a common vanishing point.
  for(let j=albums.length-1;j>=0;j--){
    if(j===0&&t<.93)continue
    const p=j===0?1:items[4-j].p,ang=(j-2)*.19+.027*sin(t*2)
    tr(540,1450+(1-p)*990,ang+.77*(1-p),1,1,()=>{
      const side=449
      box(-side/2-5,-825-5,side+10,side+10,ink)
      img(sleeves[j],-side/2,-825,side)

    })
  }
  box(0,1202,W,718,iris)
  for(let i=0;i<albums.length;i++){
    const p=ramp(t,.57+i*.085,1.04+i*.085),y=1215+i*131
    rule(50,y,50+p*978,y,ink,2.4)
    fade(p,()=>{
      tab(two(i+1),54,y+85,40,ink);text(albums[i],154,y+88,albums[i].length>19?51:59,ink,'left',700,-.047,651)
      text(discMins[i]+' min',1027,y+86,45,ink,'right',500)
    })
  }
}
function genres(a){
  const {t,drift,items,late}=a
  clear(ink)
  // A continuous form built from a family of rotating superellipses.
  const p=ramp(t,-.25,1.21)
  tr(539,793,.07*sin(1.7*t),p,p,()=>{
    for(let j=0;j<=61;j++){
      const k=j/61,u=t*1.06+k*4.3
      const r=(1-k*.92)*601,xc=sin(u)*105*k,yc=cos(u*1.6)*126*k
      const theta=.5*t+k*3.32,b=.92+.218*sin(2*u)
      tr(xc,yc,theta,1,b,()=>{
        c.beginPath();c.moveTo(-.18*r,-.92*r)
        c.bezierCurveTo(.9*r,-1.17*r,1.38*r,-.34*r,.98*r,.26*r)
        c.bezierCurveTo(.71*r,.65*r,.5*r,1.04*r,-.07*r,1.01*r)
        c.bezierCurveTo(-.99*r,.99*r,-1.33*r,-.68*r,-.18*r,-.92*r)
        c.closePath();path(ink);path(j<34?iris:lime,5.3-(j/61)*2)
      })
    }
  })
  box(0,0,W,369,grad(0,214,0,369,[ink,ink,'#10100f00']))
  folio(8,ivory,ink,t)
  text(trLabel('Tu género más escuchado','Your top genre'),51,242,61,ivory)
  tr(540,808,-.092+.029*cos(1.8*t),late,late,()=>{
    type(Math.round(genrePercent*ramp(t,.08,1.08))+'%',-390+9,-217+12,780,435,ink,'Impact',-8,11)
    type(Math.round(genrePercent*ramp(t,.08,1.08))+'%',-390,-217,780,435,lime,'Impact',-8)
  })
  box(0,1193,W,306,grad(0,1193,0,1499,['#10100f00',ink,ink]))
  reveal(G.name.toUpperCase(),41,1312,999,303,ivory,items[3].p)
  text(mm(G)+trLabel(' minutos',' minutes'),51,1724,69,lime)
  rule(53,1768,1026,1768,ivory,2)
  text(B.genres.slice(1).map(x=>x.name).join('   /   '),51,1845,40,ivory,'left',500,-.04,976)
}
function nightClock(a){
  const {t,items,drift}=a
  clear(blue)
  const Y=914,R=453
  const hrs=HAB.hours
  const q=ramp(t,-.16,1.47,gsap.parseEase('power2.inOut'))
  const orbit=TAU*q-PI*.5,theta=(1-q)*-.42
  for(let j=0;j<4;j++)dot(540,Y,R-j*57,'#9d97ff',1.8)
  for(let j=0;j<144;j++){
    const u=j*TAU/144+theta-PI/2,z=floor(j/6),x=cos(u),y=sin(u)
    const p=ramp(t,-.12+.58*j/144,.66+.56*j/144)
    const high=(j%6===0?34+114*hrs[z]/max(1,...hrs):15)
    rule(540+x*R,Y+y*R,540+x*(R-high*p),Y+y*(R-high*p),j===HAB.favoriteHour*6?lime:j===secondHour*6?ivory:iris,j%6===0?13:3.25)
  }
  oval(540,Y,R+16,R+16,lime,7,0,-PI/2,orbit)
  const x=540+(R+16)*cos(orbit),y=Y+(R+16)*sin(orbit)
  dot(x,y,37+9*sin(4*t),blue);dot(x,y,24,lime)
  dot(540,Y,252,blue)
  tr(540,Y,0,1,1,()=>{
    const number=two(Math.round((24+hour)*q)%24)+':00'
    type(number,-320,-132,640,265,ivory,'Impact',0)
  })
  ;[['00',540,395],['06',1000,1016],['12',540,1501],['18',85,1016]].forEach(([k,x,y],i)=>{if(!(i%2))tab(k+' h',x,y,31,ivory,'center')})
  folio(9,ivory,blue,t)
  text(trLabel('Tu hora favorita','Your favorite hour'),51,239,76,ivory)
  reveal(fmt(HAB.hours[hour])+trLabel(' minutos',' minutes'),51,1554,909,134,lime,items[2].p,'italic',-11)
  text(trLabel('Ventaja de ','Ahead by ')+fmt(gap)+' min',51,1793,54,ivory,'left',700,-.046,977);text(trLabel('frente a las ','compared to ')+two(secondHour)+':00.',51,1857,54,ivory,'left',500)
}
function friday(a){
  const {t,items,late}=a
  clear(red)
  folio(10,ink,red,t)
  text(trLabel('Tu día de la semana','Your day of the week'),50,242,70,ink)
  const values=HAB.weekdays,days=['D','L','M','M','J','V','S']
  const base=1150
  for(let j=0;j<7;j++){
    const p=items[j].p,x=111+j*143,z=j===HAB.favoriteWeekday,h=(values[j]/max(1,...values))*748*p
    const y=base-h,off=13*(1-p)*sin(t*2.2+j*.9)
    box(x-61,y+off,122,h-off,z?lime:ink)
    oval(x,y+off,61,27,z?lime:ink)
    for(let k=0;k<21;k++){
      const f=(k/21+t*.19)%1,r=base-f*(h-4)
      if(r>y+off+17)oval(x,r,61,26,z?ink:red,2.5)
    }
    oval(x,y+off,60,25,z?lime:ink)
    oval(x,y+off,25,11,z?ink:red)
    text(days[j],x,1231,58,ink,'center')
    if(z)ovalPen(x,1210,64,50,-.27,a.write,ivory,8)
  }
  reveal(chartDays[HAB.favoriteWeekday],42,1308,996,382,ink,late)
  text(fmt(mins(values[HAB.favoriteWeekday]))+trLabel(' minutos',' minutes'),51,1832,79,ink)
  mark(958,1806,68,ink,16,12,t*.7)
}
function streak(a){
  const {t,drift,items}=a
  const streak=HAB.longestStreak||{days:1,from:HAB.biggestDay.day,to:HAB.biggestDay.day}
  clear(ivory);folio(11,ink,ivory,t)
  text(trLabel('Tu racha más larga','Your longest streak'),50,242,68,ink)
  const p=ramp(t,.06,1.65,x=>x),val=Math.max(1,Math.ceil(streak.days*p))
  type(String(val),39,311,val>9?564:389,542,ink)
  tr(807,751,-.14-.05*sin(t*1.47),a.late,a.late,()=>{
    type(streak.days===1?trLabel('día','day'):trLabel('días','days'),-204,-81,416,183,red,'italic',-12)
    ovalPen(-2,6,232,128,-.096,a.write,red,6)
  })
  rule(52,934,1028,934,ink,3)
  text(stamp(streak.from,'long'),49,1034,55,ink,'left',700,-.04,440);text(stamp(streak.to,'long'),1028,1034,55,ink,'right',700,-.04,440)
  rule(512,1014,572,1014,ink,4);rule(550,996,572,1014,ink,4);rule(550,1032,572,1014,ink,4)
  const start=Date.parse(streak.from+'T00:00:00Z')
  const count=min(streak.days,35)
  const off=new Date(start).getUTCDay()
  const cols=['D','L','M','M','J','V','S']
  for(let j=0;j<7;j++)tab(cols[j],117+j*141,1130,38,ink,'center')
  for(let j=0;j<count;j++){
    const d=new Date(start+j*86400000),z=j+off
    const x=117+(z%7)*141,Y=1204+101*floor(z/7),i=d.getUTCDate()
    const q=ramp(t,.08+.037*j,.254+.037*j,spring)
    const bg=d.getUTCMonth()===new Date(start).getUTCMonth()?ink:lime,fg=bg===ink?ivory:ink
    if(q>0){
      if(i!==1&&j>0&&z%7!==0)box(x-141,Y-42,141*q,84,bg)
      oval(x,Y,68*q,42*q,bg)
    }
  }
  for(let j=0;j<count;j++){
    const d=new Date(start+j*86400000),z=j+off,x=117+(z%7)*141,Y=1204+101*floor(z/7)
    const on=t>.134+.037*j
    text(String(d.getUTCDate()),x,Y+16,44,on&&d.getUTCMonth()===new Date(start).getUTCMonth()?ivory:ink,'center')
    if(!j||j===streak.days-1)ovalPen(x,Y,74,48,-.14,ramp(t,.24+.037*j,.65+.037*j),red,6)
  }
  rule(52,1794,1028,1794,ink,2)
  text(english?'You listened on '+T.activeDays+' of '+span+' days':'Escuchaste música '+T.activeDays+' de '+span+' días.',50,1863,51,ink,'left',500,-.042,972)
}
// Both variations use the film clock so seeking, reduced motion and export agree.
function highlightCredit(a,h,fg,accent){
  const {title,artist}=h.track
  const when=stamp(h.from)+(h.from===h.to?'':' — '+stamp(h.to))
  rule(52,1540,1028,1540,fg,3)
  fade(a.late,()=>{
    tab(when.toUpperCase(),52,1610,39,fg)
    mark(998,1595,30,accent,7,9,a.t*2)
    text(title,47,1751,131,fg,'left',850,-.062,980,'Rubik')
    text(artist,52,1852,64,fg,'left',600,-.038,976)
  })
}
function obsession(a,h){
  const {t,items}=a
  clear(ink);folio(12,ivory,ink,t)
  text(trLabel('Tu mayor','Your biggest'),51,238,74,ivory)
  reveal(trLabel('OBSESIÓN','OBSESSION'),49,266,980,235,lime,items[0].p)
  const open=ramp(t,.14,1.01,spring),rise=ramp(t,.47,1.82,swing)
  crop(0,522,1080,672,()=>{
    // Offset parallel chevrons travel up the sleeve like a climbing equalizer.
    tr(541,904,-.17,1,1,()=>{
      for(let j=-6;j<=11;j++){
        const y=105*j+(1-rise)*364-315*((t*.23)%1)
        c.beginPath();c.moveTo(-740,y+254);c.lineTo(0,y-293);c.lineTo(740,y+254)
        path(j%3===0?pink:iris,52)
      }
    })
    tr(540,858+535*(1-open),-.13+.045*sin(t*2.8),open,open,()=>{
      box(-271,-266,574,574,ink);box(-288,-288,576,576,ivory)
      square(novel[0],0,0,551)
    })
    if(h.firstListenMs){
      const n=floor(h.firstListenMs/1000),p=ramp(t,.62,1.05,spring)
      tr(724,1090,.076,p,p,()=>{
        box(-306,-53,612,106,lime)
        text(trLabel('Al principio, solo '+n+' s','Just '+n+' s at first'),0,19,54,ink,'center',800,-.045,560)
      })
    }
  })
  const count=Math.round(lerp(h.previousPlays,h.plays,rise))
  const left=String(h.previousPlays),right=String(count)
  const width=s=>min(340,134*s.length+9)
  reveal(left,244-width(left)/2,1222,width(left),187,ivory,items[3].p)
  type(right,835-width(right)/2,1222,width(right),187,lime)
  tr(544,1317,-.20*rise,rise,rise,()=>{
    rule(-111,0,104,0,lime,23);rule(26,-71,109,4,lime,23);rule(26,71,109,-4,lime,23)
  })
  text(trLabel('Reproducciones de una semana a otra','Plays from one week to the next'),540,1495,54,ivory,'center',600,-.04,970)
  highlightCredit(a,h,ivory,lime)
}
function onRepeat(a,h){
  const {t,items}=a
  clear(pink);folio(12,ink,pink,t)
  text(trLabel('Tu canción','Your song'),51,238,74,ink)
  reveal(trLabel('EN BUCLE','ON REPEAT'),49,274,980,224,ink,items[0].p)
  const arc=ramp(t,.02,.95),progress=ramp(t,.19,1.95,soft)
  const point=p=>[540+391*sin(p),878+198*sin(2*p)]
  crop(0,514,1080,704,()=>{
    for(const [col,sw] of [[ink,184],[blue,166],[pink,5]]){
      scoped(()=>{
        c.lineCap='round';c.beginPath()
        for(let j=0;j<=192;j++)c.lineTo(...point(j/192*TAU*arc))
        path(col,sw)
      })
    }
    const phase=TAU*(progress-1)+.16*sin(t*3)
    for(let j=6;j>=0;j--){
      const [x,y]=point(phase-j*.28)
      const scale=(1-.119*j)*ramp(t,.06+j*.058,.64+j*.058,spring)
      tr(x,y,.09*sin(t*3)-j*.105,scale,scale,()=>{
        box(-244,-244,488,488,ink);box(-237,-237,474,474,j%2?lime:ivory)
        square(novel[0],0,0,450)
      })
    }
    const p=ramp(t,1.29,1.87,spring)
    tr(780,1067,.12,p,p,()=>{
      dot(0,0,128,ink);dot(0,0,120,lime)
      for(let i=0;i<2;i++)tr(0,0,PI*i,1,1,()=>{
        oval(0,0,64,54,ink,13,0,.06,2.72)
        rule(23,11,65,4,ink,13);rule(58,2,69,41,ink,13)
      })
    })
  })
  const count=String(max(1,Math.round(h.plays*progress)))
  const width=min(421,209*count.length)
  type(count,260-width/2,1243,width,229,blue)
  ovalPen(260,1357,width/2+37,143,-.1,ramp(t,1.52,2.14),blue,6)
  reveal(trLabel('VECES','TIMES'),514,1245,510,102,ink,items[4].p)
  reveal(trLabel('SEGUIDAS','IN A ROW'),514,1370,510,102,ink,items[5].p)
  highlightCredit(a,h,ink,blue)
}
function found(a){
  if(D.highlight)return D.highlight.kind==='loop'?onRepeat(a,D.highlight):obsession(a,D.highlight)
  const {t,items,drift}=a
  clear(lime);folio(12,ink,lime,t)
  text(trLabel('Tus descubrimientos','Your discoveries'),50,246,70,ink)
  reveal(String(D.discoveries.newTracks),47,322,497,415,ink,items[0].p)
  reveal(String(D.discoveries.newArtists),649,322,382,415,ink,items[2].p)
  fade(a.late,()=>{
    text(D.discoveries.newTracks===1?trLabel('canción nueva','new song'):trLabel('canciones nuevas','new songs'),48,830,54,ink,'left',700,-.044,522)
    text(D.discoveries.newArtists===1?trLabel('artista nuevo','new artist'):trLabel('artistas nuevos','new artists'),1031,829,52,ink,'right',700,-.044,403)
  })
  tr(541,1192+30*sin(t*1.8),-.09+.035*cos(t),1,1,()=>{
    const indexes=[0,1,0,2,0],xx=[-738,-384,0,384,738]
    for(let i of [1,3,2]){
      if(!novel[indexes[i]])continue
      const p=items[i].p,ang=(i-2)*.21+.032*sin(2.9*t+i)
      tr(xx[i]*p,(i-2)**2*30+770*(1-p),ang+.33*(1-p),1,1,()=>{
        const s=i===2?523+12*exp(-6*(t+.5-floor(t+.5))):430
        box(-s/2-8,-s/2-8,s+16,s+16,ivory)
        square(novel[indexes[i]],0,0,s)
      })
    }
  })
  box(0,1560,W,360,ink)
  const best=D.discoveries.topNew[0]
  if(!best)return
  text(trLabel('Tu descubrimiento más escuchado','Your top discovery'),50,1645,47,ivory,'left',500)
  reveal(best.title.toUpperCase(),45,1693,773,118,ivory,items[4].p)
  text(best.artist,47,1881,43,ivory,'left',600)
  text(mm(best),1023,1783,91,lime,'right');text(mins(best.listenedMs)===1?trLabel('minuto','minute'):trLabel('minutos','minutes'),1022,1848,38,lime,'right')
}
function recap(a){
  const {t,items,late}=a
  clear(ink)
  const end=ramp(t,3.53,4.34,swing)
  folio(13,ivory,ink,t)
  tr(540,892,0,1+.14*end,1+.14*end,()=>{
    c.translate(-540,-892)
    reveal(trLabel('ASÍ SONÓ','YOUR SOUND'),46,173,989,258,ivory,items[0].p)
    for(let i=0;i<5;i++){
      const p=items[i].p
      crop(i*221,479+(1-p)*245,221,245*p,()=>square([art[1],sleeves[1],art[0],sleeves[0],art[2]][i]||art[0],110+i*221,602,257+12*sin(t*1.89+i)))
    }
    reveal(year,45,774,989,370,lime,items[2].p);tab(range,52,1221,39,ivory);tab(T.activeDays+trLabel(' DÍAS ACTIVOS',' ACTIVE DAYS'),1028,1221,39,ivory,'right')
    const stats=[[trLabel('Minutos','Minutes'),mm(T)],[trLabel('Artista','Artist'),A?.name||'—'],[trLabel('Canción','Song'),S?.title||'—'],[trLabel('Género','Genre'),G?.name||'—']]
    stats.forEach(([k,v],i)=>{
      const y=1258+i*151,p=items[i+2].p
      rule(50,y,50+978*p,y,ivory,2)
      fade(p,()=>{text(k,51,y+101,48,ivory,'left',500);text(v,1025,y+106,72,i?ivory:lime,'right',700,-.056,717)})
    })
  })
  if(end>0){
    const L=lerp(80,1468,end)
    tr(540,960,t*1.86,L/720,L/720,()=>{
      square(record,0,0,1440);dot(0,0,224+432*end,lime)
    })
    dot(540,960,max(0,1397*end-150),lime)
    const l=ramp(t,3.99,4.69,spring)
    tr(540,960,0,l,l,()=>{
      emblem(0,-109,192,ink,lime,t*1.68-7.77)
      text('Openfy',0,270,211,ink,'center',800,-.042,868,'Rubik')
    })
  }
}
const chapters=[intro,minutes,night,topTracks,artist,topArtists,album,topAlbums,genres,nightClock,friday,streak,found,recap]
const color=[ink,lime,red,ivory,lime,ink,pink,iris,ink,blue,red,ivory,lime,ink]
function drawScene(i){
  scoped(()=>chapters[i](scene[i]))
}
function join(i,q,t){
  if(q<.00005)return
  const choice=[0,0,0,2,3,4,0,2,1,0,4,2,3,1][i]
  if(q>.99995){drawScene(i);return}
  scoped(()=>{
    const x=i===2?540:i===9?550:540,y=i===2?618:i===9?917:960
    if(choice===0){
      const R=q*1480
      dot(x,y,R+16*sin(q*PI),ivory)
      dot(x,y,R+6*sin(q*PI),ink)
      c.beginPath();c.arc(x,y,R,0,TAU)
    }else if(choice===1){
      c.beginPath()
      for(let j=0;j<9;j++){
        const p=cut(q*1.29-.29*j/8),s=(j%2?1:-1)
        c.rect(j*120-.4,s===1?H*(1-p):0,121,H*p)
      }
    }else if(choice===2){
      const y=2330*(1-q)-205
      c.beginPath();c.moveTo(-30,y+195);c.lineTo(1110,y-195);c.lineTo(1110,H+2);c.lineTo(-30,H+2);c.closePath()
    }else if(choice===3){
      tr(540,960,-.64,1,1,()=>{oval(0,0,q*1820,q*1410,red);oval(0,0,q*1770,q*1370,ink)})
      c.beginPath();c.ellipse(540,960,q*1670,q*1340,-.64,0,TAU)
    }else{
      c.beginPath()
      for(let j=0;j<7;j++){
        const p=cut(q*1.38-.38*abs(j-3)/3)
        c.rect((j%2?1-p:0)*W,274.4*j,W*p,276)
      }
    }
    c.clip();drawScene(i)
  })
}
function carryTrack(t){
  if(t>=.48||t<=-.375)return
  const p=ramp(t,-.355,.48,swing),s=lerp(1248,166,p)
  const x=lerp(540,241,p)+110*sin(PI*p),y=lerp(634,559,p)-103*sin(PI*p)
  tr(x,y,.178*sin(PI*p),1,1,()=>{
    const sz=lerp(283,s*.5,ramp(t,-.34,-.028,soft))
    fade(ramp(t,-.375,-.201),()=>{crop(-sz,-sz,sz*2,sz*2,()=>square(art[0],0,0,s))})
  })
}

function carrySleeve(t){
  if(t>=.93||t<=-.378)return
  const p=ramp(t,-.325,.885,swing),ang=-.38+.027*sin(t*2)
  const rot=lerp(-.21,ang,p)-.27*sin(p*PI)
  const x=lerp(486,540+600.5*sin(ang),p)+170*sin(PI*p)
  const y=lerp(942,1450-600.5*cos(ang),p)-186*sin(PI*p)
  const size=lerp(735,449,p)+80*sin(PI*p)
  fade(ramp(t,-.378,-.268),()=>tr(x,y,rot,1,1,()=>{
    box(-size/2-5,-size/2-5,size+10,size+10,ink)
    square(sleeves[0],0,0,size)
  }))
}
function paint(index,elapsed,photo=false,single=false){
  still=photo
  const part=schedule[index],idx=part.slot,len=part.duration
  musicTime=part.start+elapsed
  const goal=idx===13?6:4,r=.91
  const t=photo?2.55:elapsed<r?elapsed:elapsed>len-r?goal-(len-elapsed):r+(goal-2*r)*(elapsed-r)/(len-2*r)
  timeline(4*idx+t)
  const next=schedule[index+1]?.slot,prev=schedule[index-1]?.slot
  const i=!single&&t>3.62&&next===idx+1?next:idx
  if(single||[4,5].includes(idx)||[4,5,6].includes(i)||!i||(i===idx&&prev!==idx-1)||scene[i].gate>=.99995)drawScene(idx)
  else {drawScene(i-1);join(i,scene[i].gate,t)}
  if(i===3)carryTrack(scene[3].t)
  if(i===7)carrySleeve(scene[7].t)
  const tick=floor(musicTime*12)
  if(idx!==4&&idx!==5)scoped(()=>{c.globalAlpha=.40;c.translate(-((tick*91)%307),-((tick*19)%314));box(0,0,W+320,H+320,grain)})
}
return {ready:ready(),paint,dispose:()=>master.kill()}
}
