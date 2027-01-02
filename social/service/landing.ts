import { token } from './model'

// The original app relinquishes window.opener before navigating to Google.
// Only this return page can close the popup. Native browser tabs may remain open.
export function googleResult(complete: boolean) {
  const nonce = token()
  const heading = complete ? 'Acceso confirmado' : 'El acceso no se completó'
  const html = `<!doctype html><html lang="es"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Acceso · Openfy</title><link rel="icon" href="data:,">
<style nonce="${nonce}">body{margin:12vh auto;padding:24px;max-width:32rem;font:18px/1.5 system-ui;color:#f5fafa;background:#0b1816}h1{color:#74eab8;line-height:1.15}</style>
</head><body><main><h1>${heading}</h1><p>Ya puedes cerrar esta ventana y volver a Openfy.</p></main>
<script nonce="${nonce}">history.replaceState(null,'','/v1/google/return');window.close()</script></body></html>`
  return new Response(html, { headers: {
    'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer',
    'X-Content-Type-Options': 'nosniff', 'X-Robots-Tag': 'noindex, nofollow, noarchive',
    'Content-Security-Policy': "default-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'; img-src data:; style-src 'nonce-" + nonce + "'; script-src 'nonce-" + nonce + "'",
  } })
}

// The fragment is never sent to the Worker. No identifier, image or listening metadata
// appears in link previews, search indexes, server markup, analytics or the referrer.
export function landing() {
  const nonce = token()
  const html = `<!doctype html><html lang="es"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>Amigos · Openfy</title>
<meta name="robots" content="noindex,nofollow,noarchive"><link rel="icon" href="data:,">
<style nonce="${nonce}">
*{box-sizing:border-box}body{margin:0;background:#0d100f;color:#f9fbfa;font:17px/1.55 system-ui,sans-serif;min-height:100vh;display:grid;place-items:center}
main{width:min(100%,34rem);padding:2.5rem 1.5rem}strong{color:#73e9a6;font-size:1.4rem}h1{font-size:2.3rem;line-height:1.14;letter-spacing:-.04em}
p{color:#cdd2d0}a{display:inline-block;padding:.75rem 1.35rem;border-radius:2rem;font-weight:700;color:#0d100f;background:#73e9a6;text-decoration:none}
input{width:100%;padding:.9rem;font-size:1rem;font-family:inherit;border-radius:1rem;background:#1c2521;border:1px solid #415048;color:inherit}
</style></head><body><main><strong>Openfy</strong><h1>Un enlace para Amigos</h1>
<p id="help">Abre Openfy y pega este enlace en la búsqueda de Amigos para comprobar el acceso.</p>
<section hidden><a id="link">Abrir en Openfy</a><p>También puedes copiar esta referencia y pegarla en la búsqueda de Amigos.</p>
<input aria-label="Referencia de Openfy" readonly></section>
</main><script nonce="${nonce}">
const ref = /^#openfy-(profile|playlist):v1:([a-f0-9]{32})$/.exec(location.hash)
if (ref) {
  document.getElementById('help').textContent = 'Solo podrás ver lo que la otra persona haya decidido compartir contigo.'
  document.getElementById('link').href = 'openfy-social://' + ref[1] + '/' + ref[2]
  const input = document.querySelector('input')
  input.value = ref[0].slice(1)
  input.addEventListener('click', () => input.select())
  document.querySelector('section').hidden = false
}
</script></body></html>`
  return new Response(html, { headers: {
    'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer',
    'X-Content-Type-Options': 'nosniff', 'Cross-Origin-Opener-Policy': 'same-origin',
    'Content-Security-Policy': "default-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'; img-src data:; style-src 'nonce-" + nonce + "'; script-src 'nonce-" + nonce + "'",
  } })
}
