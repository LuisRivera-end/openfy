import type { RecapHostAdapter, RecapPlatform } from '../bridge/protocol'
import { blobToBase64 } from './card-renderer'
import { render, type Format, type Job } from './media'

const down = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4"/></svg>'
const icon = (path:string)=>'<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="3" width="18" height="18" rx="3"/><path d="'+path+'"/></svg>'
const play = icon('M10 8l6 4-6 4z')
export const downloadIcon = down

function download(blob:Blob,filename:string) {
  const a = document.createElement('a')
  a.href = URL.createObjectURL(blob)
  a.download = filename
  document.body.append(a)
  a.click()
  a.remove()
  setTimeout(()=>URL.revokeObjectURL(a.href),60000)
}

export function downloads(root:HTMLElement,adapter:RecapHostAdapter,refresh:()=>void) {
  const get = <T extends HTMLElement=HTMLElement>(s:string) => root.querySelector<T>(s)!
  const sheet=get<HTMLDialogElement>('#saveSheet')
  const progress=get<HTMLProgressElement>('progress')
  const status=get('#saveStatus')
  let abort:AbortController|undefined
  let pending:{id:string,done:(ok:boolean,reason?:string)=>void}|undefined
  const confirm=(id:string,ok:boolean,reason?:string)=>{if(pending?.id===id) pending.done(ok,reason)}

  async function save(blob:Blob,filename:string,platform:RecapPlatform,signal:AbortSignal,token:string) {
    if(platform==='web'){download(blob,filename);return}
    const step=384*1024
    for(let offset=0;offset<blob.size;offset+=step){
      const base64=await blobToBase64(blob.slice(offset,offset+step))
      signal.throwIfAborted()
      const id=token+'-'+offset
      await new Promise<void>((resolve,reject)=>{
        // The final iOS response waits for the user's choice in the native sheet.
        const timer=platform==='ios'&&offset+step>=blob.size?undefined:setTimeout(()=>confirm(id,false),180000)
        pending={id,done(ok,reason){clearTimeout(timer);pending=undefined;if(ok)resolve();else reject(Error(reason||'save'))}}
        adapter.send({protocol:1,type:'shareChunk',requestId:id,filename,offset,last:offset+step>=blob.size,base64})
      })
      progress.value=.9+.1*Math.min(1,(offset+step)/blob.size)
    }
  }

  function open(options:Omit<Job,'exportId'|'signal'|'progress'|'format'|'adapter'>,period:string,english:boolean) {
    if(sheet.open)return
    const {parts,index,film,canvas,platform}=options,part=parts[index]!
    const t=(es:string,en:string)=>english?en:es
    const number=String(index+1).padStart(2,'0')
    const total=parts.reduce((s,p)=>s+p.duration,0)
    status.textContent=''
    progress.hidden=true
    get('#saveTitle').textContent=t('Descargar','Download')
    get('#saveCount').textContent=t('Historia ','Story ')+number+' / '+parts.length
    get('#saveLabel').textContent=part.label
    get('#saveTrack').textContent=part.title+' · '+part.artist
    get('#completeTitle').firstChild!.textContent=t('Recap completo','Full Recap')
    get('#fullLength').textContent=parts.length+t(' historias · ',' stories · ')+Math.round(total)+' s'
    sheet.showModal()
    sheet.scrollTop=0
    refresh()
    const cover=get<HTMLCanvasElement>('#saveCover')
    film.paint(index,0,true,true)
    cover.getContext('2d')!.drawImage(canvas,0,0,cover.width,cover.height)
    const controller=new AbortController()
    abort=controller
    const buttons: HTMLButtonElement[]=[]
    function option(format:Format,label:string,detail:string,symbol:string,weight:string) {
      const button=document.createElement('button')
      buttons.push(button)
      button.type='button'
      button.dataset.format=format
      button.innerHTML=symbol+'<span class="format"><strong></strong><small></small></span><span class="weight"></span>'+down
      button.querySelector('strong')!.textContent=label
      button.querySelector('small')!.textContent=detail
      const size=button.querySelector('.weight')!
      size.textContent=weight
      button.onclick=async()=>{
        const signal=controller.signal
        const full=format==='light'||format==='full'
        const filename='Openfy-'+period.replace(/[^0-9-]/g,'')+'-'+(full?format==='light'?'720p':'1080p':number)+'.'+(full?'mp4':format)
        buttons.forEach(b=>b.disabled=true)
        progress.value=0
        progress.hidden=false
        status.textContent=t('Preparando ','Preparing ')+label+'…'
        try{
          const exportId=String(Date.now())
          const blob=await render({...options,exportId,format,adapter,signal,progress:v=>{progress.value=v*.9}})
          signal.throwIfAborted()
          // The iOS host still needs to add AAC, so the video blob isn't the final file size.
          const nativeAudio=platform==='ios'&&(format==='mp4'||full)
          if(!nativeAudio)size.textContent=blob.size<1e6?Math.ceil(blob.size/1000)+' KB':(blob.size/1e6).toFixed(1)+' MB'
          status.textContent=nativeAudio?t('Añadiendo música…','Adding music…'):t('Guardando…','Saving…')
          await save(blob,filename,platform,signal,exportId)
          if(!signal.aborted)status.textContent=nativeAudio?t('Vídeo con música listo','Video with music ready'):t('Archivo preparado · ','File ready · ')+size.textContent
        }catch(error){
          if(!signal.aborted)status.textContent=error instanceof Error&&error.message==='cancelled'?''
            : error instanceof Error&&error.message==='audio'
            ? t('No se pudo leer la música. Comprueba tu conexión o descarga las canciones.','Music unavailable. Check the connection or download the songs.')
            : t('No se pudo guardar este formato en este dispositivo.','Could not save this format on this device.')
        }finally{
          if(!signal.aborted){buttons.forEach(b=>b.disabled=false);progress.hidden=true}
        }
      }
      return button
    }
    const mb=(sec:number,light=false)=>'≈ '+(sec*(light?1.66:6.46)/8).toFixed(1)+' MB'
    const audio=t('Con sonido','With audio')
    get('#single').replaceChildren(
      option('png',t('Imagen PNG','PNG image'),'1080 × 1920 · '+t('Sin controles','No controls'),icon('M3 17l5-5 3 3 5-6 5 6'),'PNG'),
      option('gif',t('GIF animado','Animated GIF'),part.duration+' s · '+t('Sin sonido','Silent'),icon('M16 9a5 5 0 1 0 1 5M16 6v4h-4'),'GIF'),
      option('mp4',t('Vídeo MP4','MP4 video'),part.duration+' s · '+audio,play,mb(part.duration)))
    get('#complete').replaceChildren(
      option('light',t('MP4 ligero','Light MP4'),'720p · 60 FPS · '+audio,play,mb(total,true)),
      option('full',t('MP4 equilibrado','Balanced MP4'),'1080p · 60 FPS · '+audio,play,mb(total)))
  }
  function cancel(){
    abort?.abort()
    pending?.done(false)
    abort=undefined
  }
  get('#dismiss').onclick=()=>sheet.close()
  sheet.onclose=()=>{cancel();refresh()}
  sheet.onclick=e=>{if(e.target===sheet)sheet.close()}
  return {sheet,open,confirm,cancel}
}
