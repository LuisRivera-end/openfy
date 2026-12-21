/// <reference path="./gifenc.d.ts" />
import { GIFEncoder, quantize, applyPalette } from 'gifenc'
import { Muxer, ArrayBufferTarget } from 'mp4-muxer'
import type { Chapter } from '../engine/score'
import type { Film } from '../engine/film'
import type { RecapHostAdapter, RecapPlatform } from '../bridge/protocol'

export type Format = 'png' | 'gif' | 'mp4' | 'light' | 'full'
export interface Job {
  canvas: HTMLCanvasElement
  film: Film
  parts: Chapter[]
  index: number
  format: Format
  adapter: RecapHostAdapter
  platform: RecapPlatform
  exportId: string
  signal: AbortSignal
  progress: (value:number) => void
}
const wait = (ms=0) => new Promise<void>(resolve=>setTimeout(resolve,ms))
const surface = (width:number) => Object.assign(document.createElement('canvas'),{width,height:width*16/9})
const rate = 48000

async function animated(job:Job) {
  const gif = GIFEncoder(), canvas = surface(324)
  const ctx = canvas.getContext('2d',{willReadFrequently:true})!
  const length = job.parts[job.index]!.duration
  const frames = Math.round(length*12)
  const at = (i:number) => Math.round(i*length*100/frames)*10
  for (let i=0;i<frames;i++) {
    job.signal.throwIfAborted()
    job.film.paint(job.index,at(i)/1000,false,true)
    ctx.drawImage(job.canvas,0,0,canvas.width,canvas.height)
    const pixels = ctx.getImageData(0,0,canvas.width,canvas.height).data
    const palette = quantize(pixels, 192)
    gif.writeFrame(applyPalette(pixels,palette),canvas.width,canvas.height,{palette,delay:at(i+1)-at(i),repeat:0})
    job.progress((i+1)/frames)
    if (i%3===0) await wait()
  }
  gif.finish()
  return new Blob([gif.bytes()],{type:'image/gif'})
}

// Keep the original AAC cuts in the host. A WebKit recorder may produce a
// playable MP4 with a silent audio track even if Web Audio decoded the song.
export async function prepareIOSAudio(job:Pick<Job,'exportId'|'signal'|'progress'>, parts:Chapter[]) {
  for (const [index,part] of parts.entries()) {
    job.signal.throwIfAborted()
    if (!part.trackKey) throw Error('audio')
    const params=new URLSearchParams({key:part.trackKey,cue:String(part.cue),ms:String(Math.round(part.duration*1000)),
      exportId:job.exportId,index:String(index),count:String(parts.length)})
    const response=await fetch('/audio?'+params,{signal:job.signal,cache:'no-store'})
    if (!response.ok) throw Error('audio')
    job.progress(.15*(index+1)/parts.length)
  }
}

// The desktop host decodes just the requested cut. Android and the web use
// their normal library URLs. Keep only one decoded song alive at a time.
async function mix(job:Job, parts:Chapter[], duration:number) {
  const context = new OfflineAudioContext(2,1,rate)
  const output = context.createBuffer(2,Math.round(duration*rate),rate)
  let pos=0
  for (const part of parts) {
    job.signal.throwIfAborted()
    const key = part.trackKey
    if (!key) throw Error('audio')
    const params = new URLSearchParams({key,cue:String(part.cue),ms:String(Math.round(part.duration*1000))})
    const url = job.adapter.audioUrl ? job.adapter.audioUrl(key) : '/audio?'+params
    if (!url) throw Error('audio')
    const response = await fetch(url,{signal:job.signal})
    if (!response.ok) throw Error('audio')
    const audio = await context.decodeAudioData(await response.arrayBuffer())
    const count = Math.round(part.duration*rate)
    const first = job.platform==='windows' ? 0 :
      Math.max(0, Math.min(audio.length-count, Math.round(audio.length*part.cue/1000)))
    for (let ch=0;ch<2;ch++) {
      const from=audio.getChannelData(Math.min(audio.numberOfChannels-1,ch)), to=output.getChannelData(ch)
      for(let i=0;i<count;i++) to[pos+i]=from[(first+i)%audio.length]!*Math.min(1,i/4800,(count-1-i)/7200)
    }
    pos+=count
    job.progress(.15*pos/output.length)
  }
  return output
}

function cinema(job:Job) {
  const single=job.format==='mp4', light=job.format==='light'
  const parts=single?[job.parts[job.index]!]:job.parts
  const duration=parts.reduce((t,s)=>t+s.duration,0)
  const canvas=light?surface(720):job.canvas
  const ctx=canvas.getContext('2d')!
  let index=single?job.index:0
  return {parts,duration,canvas,bitrate:light?1500000:6300000,draw(t:number){
    while(!single&&job.parts[index+1]&&t>=job.parts[index+1]!.start)index++
    job.film.paint(index,single?t:t-job.parts[index]!.start,false,single)
    if (light) ctx.drawImage(job.canvas,0,0,canvas.width,canvas.height)
    job.progress(.15+.85*t/duration)
  }}
}

// WebKit can expose MP4 recording in contexts without WebCodecs.
async function record(job:Job, movie:ReturnType<typeof cinema>, audio:AudioBuffer|null) {
  if(typeof MediaRecorder==='undefined'||!MediaRecorder.isTypeSupported('video/mp4')) throw Error('codec')
  movie.draw(0)
  const stream=movie.canvas.captureStream(60)
  const ctx=audio?new AudioContext({sampleRate:rate}):null
  const clock=()=>ctx?ctx.currentTime:performance.now()/1000
  try{
    const source=ctx?.createBufferSource()
    if(ctx&&source&&audio){
      const dest=ctx.createMediaStreamDestination()
      source.buffer=audio
      source.connect(dest)
      stream.addTrack(dest.stream.getAudioTracks()[0]!)
      await ctx.resume()
    }
    const recorder=new MediaRecorder(stream,{mimeType:'video/mp4',videoBitsPerSecond:movie.bitrate,audioBitsPerSecond:160000})
    const chunks: Blob[]=[]
    return await new Promise<Blob>((resolve,reject)=>{
      recorder.ondataavailable=e=>{if(e.data.size)chunks.push(e.data)}
      recorder.onerror=()=>reject(Error('codec'))
      recorder.onstop=()=>resolve(new Blob(chunks,{type:'video/mp4'}))
      recorder.start(1000)
      const start=clock()
      source?.start()
      const step=()=>{
        if(recorder.state==='inactive')return
        const t=clock()-start
        if(job.signal.aborted||t>=movie.duration){recorder.stop();return}
        movie.draw(t)
        requestAnimationFrame(step)
      }
      job.signal.addEventListener('abort',()=>{if(recorder.state!=='inactive')recorder.stop()},{once:true})
      step()
    })
  }finally{
    stream.getTracks().forEach(t=>t.stop())
    await ctx?.close()
  }
}

async function video(job:Job) {
  const movie=cinema(job), {canvas,duration,draw}=movie
  let audio:AudioBuffer|null=null
  try{
    if(job.platform==='ios')await prepareIOSAudio(job,movie.parts)
    else audio=await mix(job,movie.parts,duration)
  }catch{throw Error('audio')}
  job.signal.throwIfAborted()
  let config:VideoEncoderConfig={codec:'avc1.42002a',width:canvas.width,height:canvas.height,
    bitrate:movie.bitrate,framerate:60,latencyMode:'quality',avc:{format:'avc'}}
  const sound:AudioEncoderConfig={codec:'mp4a.40.2',numberOfChannels:2,sampleRate:rate,bitrate:160000}
  if(typeof VideoEncoder==='undefined'||(audio&&typeof AudioEncoder==='undefined'))return record(job,movie,audio)
  if(!(await VideoEncoder.isConfigSupported(config)).supported){
    if(!audio)return record(job,movie,audio)
    // Chromium on Android may expose only a software VP9 encoder to WebViews.
    config={codec:'vp09.00.41.08',width:canvas.width,height:canvas.height,bitrate:movie.bitrate,
      framerate:60,latencyMode:'quality'}
    if(!(await VideoEncoder.isConfigSupported(config)).supported)return record(job,movie,audio)
  }
  if(audio&&!(await AudioEncoder.isConfigSupported(sound)).supported){
    // Some Android WebViews only expose Opus. Keep the deterministic video clock.
    sound.codec='opus'
    if(!(await AudioEncoder.isConfigSupported(sound)).supported)return record(job,movie,audio)
  }
  const target=new ArrayBufferTarget()
  const muxer=new Muxer({target,fastStart:'in-memory',firstTimestampBehavior:'offset',
    video:{codec:config.codec.startsWith('vp09')?'vp9':'avc',width:canvas.width,height:canvas.height,frameRate:60},
    audio:audio?{codec:sound.codec==='opus'?'opus':'aac',numberOfChannels:2,sampleRate:rate}:undefined})
  let failed=false
  const error=()=>{failed=true}
  const ve=new VideoEncoder({output:(chunk,meta)=>muxer.addVideoChunk(chunk,meta),error})
  const ae=audio?new AudioEncoder({output:(chunk,meta)=>muxer.addAudioChunk(chunk,meta),error}):null
  try{
    ve.configure(config)
    ae?.configure(sound)
    const frames=Math.round(duration*60)
    let sample=0
    for(let i=0;i<frames;i++){
      job.signal.throwIfAborted()
      if(failed)throw Error('codec')
      draw(i/60)
      const timestamp=Math.round(i*1e6/60)
      const frame=new VideoFrame(canvas,{timestamp,duration:Math.round((i+1)*1e6/60)-timestamp})
      try{ve.encode(frame,{keyFrame:i%120===0})}finally{frame.close()}
      while(audio&&ae&&sample<(i+1)*800&&sample<audio.length){
        const n=Math.min(audio.length-sample,960)
        const data=new Float32Array(n*2)
        for(let ch=0;ch<2;ch++)audio.copyFromChannel(data.subarray(ch*n,(ch+1)*n),ch,sample)
        const block=new AudioData({format:'f32-planar',sampleRate:rate,numberOfFrames:n,numberOfChannels:2,timestamp:Math.round(sample*1e6/rate),data})
        try{ae.encode(block)}finally{block.close()}
        sample+=n
      }
      if(i%8===0)await wait()
      while(!failed&&(ve.encodeQueueSize>5||(ae&&ae.encodeQueueSize>12))){job.signal.throwIfAborted();await wait(4)}
    }
    await Promise.all([ve.flush(),ae?.flush()])
    if(failed)throw Error('codec')
    muxer.finalize()
    return new Blob([target.buffer],{type:'video/mp4'})
  }finally{
    if(ve.state!=='closed')ve.close()
    if(ae&&ae.state!=='closed')ae.close()
  }
}

export async function render(job:Job) {
  await job.film.ready
  job.signal.throwIfAborted()
  if(job.format==='gif')return animated(job)
  if(job.format!=='png')return video(job)
  job.film.paint(job.index,0,true,true)
  return new Promise<Blob>((resolve,reject)=>job.canvas.toBlob(b=>b?resolve(b):reject(Error('png')),'image/png'))
}
