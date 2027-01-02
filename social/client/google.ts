import { onBeforeUnmount, ref } from 'vue'
import type { SocialController } from './controller'

// Open a browsing context during the user gesture. Only the isolated return page
// should close it after navigation. Desktop and phone shells use the system browser.
export function useGoogleAccess(client: SocialController) {
  const googlePending = ref(false)
  let cancelled = false
  function cancelGoogle() { cancelled = true }
  onBeforeUnmount(cancelGoogle)

  async function googleCredential() {
    const web = client.host.platform === 'Web'
    const popup = web ? window.open('about:blank', '_blank') : null
    if (web && !popup) throw new Error('Permite las ventanas emergentes para usar Google o entra con tu correo.')
    if (popup) popup.opener = null
    cancelled = false
    googlePending.value = true
    let navigated = false
    try {
      return await client.transport.google(url => {
        if (popup) {
          if (popup.closed) throw new Error('Cerraste la ventana de Google. Vuelve a intentarlo.')
          popup.location.replace(url)
          navigated = true
        } else client.host.external(url)
      }, () => cancelled)
    } finally {
      googlePending.value = false
      if (!navigated) popup?.close()
    }
  }
  return { googlePending, googleCredential, cancelGoogle }
}
