import type { RecapHostAdapter, RecapHostToPlayerMessage, RecapInitPayload } from '../bridge/protocol'
import { createRecapI18n } from '../core/i18n'
import { loadImageElement } from '../core/artwork'
import { buildSlideAnnouncement } from '../scenes'
import { attachKeyboardShortcuts, attachStageGestures } from './gestures'
import { createFilm, type Film } from './film'
import { score, type Chapter } from './score'
import { layout } from './layout'
import { downloads, downloadIcon } from '../share/downloads'

export interface RecapPlayerState {
  index:number
  total:number
  slideId:string
  paused:boolean
  muted:boolean
  reduced:boolean
}
export interface RecapPlayerController {
  receive(msg:RecapHostToPlayerMessage):void
  getState():RecapPlayerState
  dispose():void
}
const number=(n:number)=>String(n).padStart(2,'0')
const clock=(s:number)=>Math.floor(s/60)+':'+number(Math.floor(s%60))
function node(tag:string,content:string){
  const item=document.createElement(tag)
  item.textContent=content
  return item
}

export function mountRecapPlayer(container:HTMLElement,adapter:RecapHostAdapter,init?:RecapInitPayload):RecapPlayerController {
  const root=document.createElement('div')
  root.className='recap-cinema-root'
  root.innerHTML=layout
  container.append(root)
  const get=<T extends HTMLElement=HTMLElement>(s:string)=>root.querySelector<T>(s)!
  const stage=get<HTMLCanvasElement>('.screen canvas'),slider=get<HTMLInputElement>('input')
  const list=get('.list'),progress=get('.story-progress'),screen=get('.screen')
  const buttons:HTMLButtonElement[]=[]
  const images=new Map<string,Promise<HTMLImageElement>>()
  const loader=(src:string)=>{
    if(!images.has(src)){
      const artwork=adapter.loadArtworkImage?.(src,1024)??loadImageElement(adapter.resolveArtworkUrl(src,1024))
      images.set(src,new Promise((resolve,reject)=>{
        const timer=setTimeout(()=>reject(Error('Artwork timeout')),4500)
        artwork.then(resolve,reject).finally(()=>clearTimeout(timer))
      }))
    }
    return images.get(src)!
  }
  let config:RecapInitPayload|undefined,parts:Chapter[]=[],film:Film|undefined
  let index=0,elapsed=0,total=0,last=0,frame=0,generation=0
  let paused=false,held=false,host=false,muted=false,reduced=false,ended=false,disposed=false,ready=false
  let reported:boolean|undefined
  let pendingSave:number|undefined
  let pendingUpdate:RecapInitPayload|undefined
  const panel=downloads(root,adapter,()=>{
    if(!panel.sheet.open&&pendingUpdate){const update=pendingUpdate;pendingUpdate=undefined;prepare(update,true)}
    refresh()
  })
  const t=(es:string,en:string)=>config?.locale==='en-US'?en:es
  const isPaused=()=>paused||host||held||document.hidden||panel.sheet.open||ended
  // Highlight counters finish after the entrance. Choose a settled point for static playback.
  const settledTime=(part?:Chapter)=>part?.slot===12 && config?.summary.highlight ? part.duration*.68 : 2.55
  function draw(){
    if(!ready||!film||panel.sheet.open)return
    film.paint(index,reduced?settledTime(parts[index]):elapsed,false,reduced)
    const pos=parts[index]!.start+elapsed
    slider.value=String(pos)
    slider.style.setProperty('--done',(100*pos/total)+'%')
    get('#elapsed').textContent=clock(ended?Math.round(pos):pos)
  }
  function tick(now:number){
    frame=0
    if(!ready||disposed||isPaused()||reduced)return
    elapsed+=last?Math.min(.25,(now-last)/1000):0
    last=now
    if(elapsed>=parts[index]!.duration){
      if(index===parts.length-1){ended=true;elapsed=parts[index]!.duration;refresh();return}
      seek(index+1)
      return
    }
    draw()
    frame=requestAnimationFrame(tick)
  }
  function refresh(){
    if(disposed)return
    const stop=isPaused()
    if(reported!==stop&&ready){
      reported=stop
      adapter.send({protocol:1,type:'playbackPaused',paused:stop})
    }
    const toggle=get('#toggle'),volume=get('#volume')
    toggle.setAttribute('aria-label',stop?t('Reproducir','Play'):t('Pausar','Pause'))
    toggle.innerHTML='<svg viewBox="0 0 24 24"><path d="'+(stop?'M6 3 21 12 6 21Z':'M5 4h5v16H5zM14 4h5v16h-5z')+'"/></svg>'
    volume.setAttribute('aria-label',muted?t('Activar sonido','Unmute'):t('Silenciar','Mute'))
    volume.setAttribute('aria-pressed',String(muted))
    volume.innerHTML='<svg viewBox="0 0 24 24"><path d="M3 9h4l5-4v14l-5-4H3Z"/><path d="'+(muted?'m16 10 5 5m0-5-5 5':'M16 8q4 4 0 8m3-11q7 7 0 14')+'"/></svg>'
    last=0
    cancelAnimationFrame(frame)
    draw()
    if(ready&&!stop&&!reduced)frame=requestAnimationFrame(tick)
  }
  function seek(target:number,local=0,emit=true){
    if(!config||!parts.length||panel.sheet.open)return
    index=Math.max(0,Math.min(parts.length-1,target))
    const part=parts[index]!
    ended=false
    elapsed=Math.min(local,part.duration)
    const i18n=createRecapI18n(config.locale)
    const announcement=buildSlideAnnouncement(config.summary,part,i18n)
    stage.dataset.slide=part.id
    stage.dataset.settled=String(reduced||elapsed>=2)
    stage.setAttribute('aria-label',announcement)
    get('.announce').textContent=announcement
    get('#where').textContent=number(index+1)+' / '+parts.length+' · '+part.label
    get('#clip').textContent=part.duration+' s'
    get('#name').textContent=part.title
    get('#who').textContent=part.artist
    get('#why').textContent=announcement
    progress.setAttribute('aria-valuenow',String(index+1))
    buttons.forEach((b,i)=>{
      b.setAttribute('aria-current',String(i===index))
      progress.children[i]!.classList.toggle('current',i<=index)
    })
    const row=list.children[index] as HTMLElement
    const y=row.getBoundingClientRect().top-list.getBoundingClientRect().top
    if(y<0||y+row.offsetHeight>list.clientHeight)list.scrollTop+=y-list.clientHeight*.38
    if(ready&&emit){
      adapter.send({protocol:1,type:'slideChanged',index,total:parts.length,slideId:part.id,trackKey:part.trackKey,
        contiguousDwellMs:Math.round(part.duration*1000),announcement,cue:part.cue,positionMs:Math.round(elapsed*1000)})
      if(isPaused())reported=undefined
      if(part.id==='summary')adapter.send({protocol:1,type:'seen',periodId:config.summary.periodId})
    }
    refresh()
  }
  function openSave(i:number){
    if(!ready){pendingSave=i;return}
    if(film&&config)panel.open({canvas:stage,film,parts,index:i,platform:config.platform},config.summary.periodId,config.locale==='en-US')
  }
  function rows(){
    list.replaceChildren()
    progress.replaceChildren()
    buttons.length=0
    progress.setAttribute('aria-valuemax',String(parts.length))
    progress.setAttribute('aria-label',t('Historia','Story'))
    parts.forEach((p,i)=>{
      const pair=document.createElement('div'),row=document.createElement('button'),save=document.createElement('button')
      const col=document.createElement('span')
      pair.className='pair'
      row.className='row'
      row.dataset.chapter=String(i+1)
      col.append(node('strong',p.label),node('small',p.title+' · '+p.artist))
      row.append(node('b',number(i+1)),col,node('time',clock(p.start)))
      row.onclick=()=>{paused=false;seek(i);root.scrollTop=0}
      save.className='rowSave'
      save.innerHTML=downloadIcon
      save.title=t('Descargar historia ','Download story ')+number(i+1)+' · '+p.label
      save.setAttribute('aria-label',save.title)
      save.setAttribute('aria-haspopup','dialog')
      save.onclick=()=>openSave(i)
      pair.append(row,save)
      list.append(pair)
      buttons.push(row)
      const segment=document.createElement('span')
      segment.className='story-seg'
      progress.append(segment)
    })
  }
  function prepare(payload:RecapInitPayload,update=false){
    if(panel.sheet.open){pendingUpdate=payload;return}
    const gen=++generation
    config=payload
    const {summary,safeArea}=payload,english=payload.locale==='en-US'
    const next=score(summary,english)
    if(!update){
      ready=false
      index=payload.initialSlideIndex??0
      elapsed=0
      host=!!payload.initialPaused
      muted=!payload.audioStarted||!!payload.audioMuted
      reduced=payload.reducedMotion??matchMedia('(prefers-reduced-motion: reduce)').matches
      if(safeArea)for(const [k,v] of Object.entries(safeArea))root.style.setProperty('--safe-'+k,v+'px')
    }
    function install(){
      parts=next
      total=Math.round(parts.reduce((s,p)=>s+p.duration,0)*100)/100
      slider.max=String(total)
      get('#end').textContent=clock(Math.round(total))
      get('.dates span').textContent=summary.from+' — '+summary.to
      get('.trackTitle').firstChild!.textContent=t('Historias','Stories')
      get('.trackTitle span').textContent=parts.length+t(' historias · ',' stories · ')+new Set(parts.map(p=>p.trackKey)).size+t(' canciones',' songs')
      get('#openSave').lastChild!.textContent=t('Descargar','Download')
      get('#closeRecap').setAttribute('aria-label',t('Cerrar','Close'))
      rows()
    }
    if(!ready){install();seek(index,elapsed,false)}
    const replacement=createFilm(stage,summary,next,loader,english)
    replacement.ready.then(()=>{
      if(disposed||generation!==gen){replacement.dispose();return}
      if(panel.sheet.open){replacement.dispose();pendingUpdate=payload;return}
      const initial=!ready
      const before=parts[index]?.trackKey
      film?.dispose()
      film=replacement
      ready=true
      if(!initial)install()
      seek(index,elapsed,initial||before!==parts[index]?.trackKey)
      if(pendingSave!==undefined){openSave(Math.min(parts.length-1,pendingSave));pendingSave=undefined}
    }).catch(()=>{
      if(!disposed&&gen===generation)get('#fail').textContent=t('No se pudo mostrar la historia.','Could not display the story.')
    })
  }
  const next=()=>seek(index+1===parts.length?0:index+1)
  const prev=()=>seek(index-1)
  const toggle=()=>{if(ended){paused=false;seek(0)}else{paused=!paused;refresh()}}
  const mute=()=>adapter.send({protocol:1,type:'toggleMute'})
  function close(){
    if(panel.sheet.open){panel.sheet.close();return}
    if(screen.classList.contains('is-large')){screen.classList.remove('is-large');return}
    adapter.send({protocol:1,type:'close',reason:'user'})
  }
  get('#volume').onclick=mute
  get('#prev').onclick=prev
  get('#next').onclick=next
  get('#toggle').onclick=toggle
  get('#expand').onclick=()=>screen.classList.add('is-large')
  get('.leave').onclick=close
  get('#openSave').onclick=()=>openSave(index)
  get('#closeRecap').onclick=close
  slider.oninput=()=>{
    const value=Number(slider.value)
    const target=parts.reduce((n,p,i)=>value>=p.start?i:n,0)
    seek(target,value-parts[target]!.start,false)
  }
  slider.onchange=()=>seek(index,elapsed)
  const detach=attachStageGestures(stage,{onPrev:prev,onNext:next,onHoldStart(){held=true;refresh()},onHoldEnd(){held=false;refresh()}})
  const keys=attachKeyboardShortcuts(document,{
    isEnabled:()=>!panel.sheet.open&&document.activeElement!==slider,
    onNext:next,onPrev:prev,onClose:close,onToggleMute:mute,onTogglePause:toggle,
    onTab(e){
      const nodes=Array.from(root.querySelectorAll<HTMLElement>('button,input')).filter(n=>n.getClientRects().length)
      if(!nodes.length)return
      const i=nodes.indexOf(document.activeElement as HTMLElement)
      e.preventDefault()
      nodes[(i+(e.shiftKey?-1:1)+nodes.length)%nodes.length]?.focus()
    },
  })
  slider.onkeydown=e=>{if(e.key==='Escape')close()}
  document.addEventListener('visibilitychange',refresh)
  if(init)prepare(init)
  return {
    receive(msg){
      if(disposed)return
      switch(msg.type){
        case 'init':prepare(msg.payload);break
        case 'updateSummary':if(config)prepare({...config,summary:msg.summary},true);break
        case 'audioState':muted=!msg.started||msg.muted;refresh();break
        case 'setPaused':host=msg.paused;refresh();break
        case 'shareResult':panel.confirm(msg.requestId,msg.ok,msg.error);break
        case 'command':{
          const cmd=msg.command
          switch(cmd.type){
            case 'seekSlide':seek(cmd.index,cmd.settled?settledTime(parts[cmd.index]):0);break
            case 'next':next();break
            case 'prev':prev();break
            case 'togglePause':toggle();break
            case 'toggleMute':mute();break
            case 'close':close();break
            case 'share':openSave(index);break
          }
        }
      }
    },
    getState:()=>({index,total:parts.length,slideId:parts[index]?.id??'intro',paused:isPaused(),muted,reduced}),
    dispose(){
      disposed=true
      panel.cancel()
      cancelAnimationFrame(frame)
      document.removeEventListener('visibilitychange',refresh)
      detach();keys();film?.dispose();images.clear();root.remove()
    }
  }
}
