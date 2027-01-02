import { ref } from 'vue'
import { shareText, type SocialTarget } from '../../shared/links'
import type { FormContext } from './access'
import { button, text, type Action, type Sheet } from './model'

interface Item { id: string, name: string }
/** Twin of ShareLink.vue. */
export function shareLinks(ctx: FormContext, kind: SocialTarget['kind']) {
  const c = ctx.client
  const item = ref<Item>(), status = ref<'idle'|'copying'|'copied'|'manual'|'system'>('idle'), copied = ref('')
  const link = (id: string) => shareText(c.state.origin, kind, id)
  let revision = 0, reset: ReturnType<typeof setTimeout> | undefined
  function close() {
    revision++
    clearTimeout(reset)
    item.value = undefined
    copied.value = ''
    status.value = 'idle'
  }
  async function copy(target: Item) {
    const id = ++revision
    clearTimeout(reset)
    status.value = 'copying'
    const done = await ctx.copy?.(link(target.id)).then(() => true, () => false)
    if (id !== revision) return
    if (!done) { status.value = 'manual'; item.value = target; return }
    status.value = 'copied'
    copied.value = target.id
    reset = setTimeout(() => { status.value = 'idle'; copied.value = '' }, 2600)
  }
  async function send(target: Item) {
    const id = ++revision
    status.value = 'system'
    const done = await ctx.share!(link(target.id), target.name).then(() => true, () => false)
    if (id !== revision) return
    if (done) close()
    else status.value = 'manual'
  }
  return {
    close,
    shown: () => !!item.value,
    copy: (key: string, target: Item): Action => {
      const done = copied.value === target.id && status.value === 'copied'
      return { key, label: done ? 'Copiado' : 'Copiar enlace', icon: done ? 'check' : 'copy', run: () => copy(target) }
    },
    share: (key: string, target: Item): Action => ({ key, label: 'Compartir', icon: 'share', run: () => { close(); item.value = target } }),
    sheet(): Sheet | undefined {
      const target = item.value
      if (!target) return
      return { key: 'link', title: kind === 'profile' ? 'Compartir perfil' : 'Compartir playlist', nodes: [
        text('linkName', target.name, 'heading'),
        { kind: 'code', key: 'linkText', label: 'Enlace de Openfy', text: link(target.id) },
        text('linkHint', status.value === 'manual' ? 'Selecciona el enlace y cópialo con el menú del dispositivo.' :
          'El enlace respeta los permisos de ' + (kind === 'profile' ? 'este perfil' : 'esta playlist') + '. También puedes pegarlo en la búsqueda de Amigos.', 'hint', { live: true }),
        button('linkCopy', status.value === 'copied' ? 'Enlace copiado' : status.value === 'copying' ? 'Copiando…' : 'Copiar enlace', () => copy(target),
          { tone: 'primary', icon: status.value === 'copied' ? 'check' : 'copy', disabled: status.value === 'copying' }),
        ...(ctx.share ? [button('linkShare', 'Compartir con…', () => send(target), { icon: 'share', disabled: status.value === 'system' })] : []),
      ] }
    },
  }
}
