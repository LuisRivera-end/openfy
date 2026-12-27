export const layout = `<div class="wrap">
<header><div class="brand"><svg viewBox="0 0 32 32" aria-hidden="true"><circle cx="16" cy="16" r="14.8" fill="currentColor" stroke="none"/><circle cx="16" cy="16" r="8.8" stroke="#10110f" stroke-width="2"/><circle cx="16" cy="16" r="3.4" fill="#10110f" stroke="none"/><path d="M21 7v10" stroke="#10110f" stroke-width="3.4"/></svg>Openfy</div>
<div class="dates"><span></span><button type="button" id="openSave" aria-controls="saveSheet" aria-haspopup="dialog"><svg viewBox="0 0 24 24"><path d="M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4"/></svg>Descargar</button><button id="closeRecap" aria-label="Cerrar"><svg viewBox="0 0 24 24"><path d="m5 5 14 14M19 5 5 19"/></svg></button></div></header>
<main><div class="screen"><canvas width="1080" height="1920"></canvas><button class="leave" aria-label="Salir"><svg viewBox="0 0 24 24"><path d="m5 5 14 14M19 5 5 19"/></svg></button></div>
<aside class="rc-scene-layer"><div class="story-progress" role="progressbar" aria-valuemin="1"></div><div class="announce" aria-live="polite"></div>
<div class="kicker"><span id="where"></span><span class="snip" id="clip"></span></div>
<h1 id="name"></h1><p id="who"></p><p id="why"></p>
<div class="control story-controls">
<button class="side" id="volume" aria-label="Silenciar"></button>
<button id="prev" aria-label="Historia anterior"><svg viewBox="0 0 24 24"><path d="M5 4v16M19 5 8 12l11 7Z" fill="currentColor"/></svg></button>
<button id="toggle" class="mainButton" aria-label="Reproducir"></button>
<button id="next" aria-label="Historia siguiente"><svg viewBox="0 0 24 24"><path d="M19 4v16M5 5l11 7-11 7Z" fill="currentColor"/></svg></button>
<button class="expand" id="expand" aria-label="Pantalla completa"><svg viewBox="0 0 24 24"><path d="M9 4H4v5m11-5h5v5m0 6v5h-5m-6 0H4v-5"/></svg></button>
</div>
<div class="timeline"><span id="elapsed">0:00</span><input type="range" min="0" max="0" step="0.01" value="0" aria-label="Posición del video"><span id="end">0:00</span></div>
<div class="trackTitle">Historias<span></span></div>
<div class="list" aria-label="Capítulos"></div><div id="fail" role="alert"></div></aside></main></div>
<dialog id="saveSheet" aria-labelledby="saveTitle" aria-describedby="saveCount saveLabel">
<div class="saveBody">
  <div class="dialogTop">
    <h2 id="saveTitle">Descargar</h2>
    <button type="button" id="dismiss" aria-label="Cerrar descargas" autofocus><svg viewBox="0 0 24 24" aria-hidden="true"><path d="m6 6 12 12M18 6 6 18"/></svg></button>
  </div>
  <section aria-labelledby="saveCount saveLabel">
    <div class="preview">
      <canvas class="cover" id="saveCover" width="180" height="320"></canvas>
      <div><p id="saveCount"></p><h3 id="saveLabel"></h3><p id="saveTrack"></p></div>
    </div>
    <div class="exportGroup" id="single"></div>
  </section>
  <section aria-labelledby="completeTitle">
    <h3 class="dialogTitle" id="completeTitle">Recap completo <small id="fullLength"></small></h3>
    <div class="exportGroup" id="complete"></div>
  </section>
  <progress hidden max="1"></progress><div id="saveStatus" role="status"></div>
</div>
</dialog>`
