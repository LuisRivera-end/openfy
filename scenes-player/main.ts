import { createApp, watch, watchEffect } from 'vue'
import { createPinia } from 'pinia'
import { useAppearanceStore } from '../app/stores/appearance'
import OIcon from '../app/components/OIcon.vue'
import ScenesChoice from '../app/components/ScenesChoice.vue'
import ScenesPresets from '../app/components/ScenesPresets.vue'
import ScenesGallery from '../app/components/ScenesGallery.vue'
import ScenesPreview from '../app/components/ScenesPreview.vue'
import { connect, mobile, options, send } from './bridge'
import SceneHost from './SceneHost.vue'
import '../app/assets/main.css'
import './host.css'

connect(() => {
  const app = createApp(SceneHost)
  app.use(createPinia())
  app.config.errorHandler = () => send({ type: 'failed' })
  for (const [name, component] of Object.entries({ OIcon, ScenesChoice, ScenesGallery, ScenesPresets, ScenesPreview })) {
    app.component(name, component)
  }

  const appearance = useAppearanceStore()
  watchEffect(() => {
    appearance.effects = options.effects
    appearance.motionUi = options.motion
    appearance.transparency = options.transparency
  })

  if (!mobile) {
    // Settings and Big Picture can be open on different monitors. Persist with the
    // web store and relay completed edits, never a track, cover or lyrics.
    const channel = new BroadcastChannel('openfy-scenes')
    const snapshot = () => JSON.stringify(appearance.scenesSnapshot())
    let received = ''
    watch(snapshot, value => {
      if (value !== received) channel.postMessage(value)
      received = ''
    }, { flush: 'post' })
    channel.onmessage = ({ data }) => {
      if (data === snapshot()) return
      appearance.mirrorScenes(JSON.parse(data))
      received = snapshot()
    }
    window.addEventListener('pagehide', () => { channel.close(); app.unmount() }, { once: true })
  }
  app.mount('#app')
})
