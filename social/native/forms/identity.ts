import { ref } from 'vue'
import type { Credential } from '../../client/transport'
import { googleAccess, type FormContext } from './access'
import { button, field, text, type Node } from './model'

const months = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic']
/** The engines of the phones have no `Intl`, so every app writes dates the same way. */
export function moment(at: number, time = true) {
  const d = new Date(at), day = d.getDate() + ' ' + months[d.getMonth()] + ' ' + d.getFullYear()
  return time ? day + ', ' + d.getHours() + ':' + String(d.getMinutes()).padStart(2, '0') : day
}

/** Asks again who is there before a change that the service protects. */
export function identity(ctx: FormContext) {
  const c = ctx.client, s = c.state
  const email = ref(''), password = ref(''), google = googleAccess(ctx)
  return {
    cancel: () => google.cancel(),
    clear() { password.value = '' },
    async credentials(withGoogle: boolean): Promise<Credential> {
      if (withGoogle) return google.credential()
      if (!/^\S+@\S+$/.test(email.value.trim())) throw new Error('Escribe un correo electrónico válido.')
      if (!password.value) throw new Error('Escribe tu contraseña.')
      const result = await c.transport.email(s.config!, email.value.trim(), password.value, 'login')
      password.value = ''
      return result
    },
    waiting: (): Node[] => google.pending.value ? [button('cancelGoogle', 'Cancelar acceso con Google', google.cancel, { tone: 'link' })] : [],
    nodes(confirm: (google: boolean) => unknown, label: string, googleLabel: string, disabled: boolean, danger = false): Node[] {
      return [
        text('identityTitle', 'Confirma tu identidad', 'heading'),
        field('email', 'Correo', email, { input: 'email', complete: 'email', max: 254 }),
        field('password', 'Contraseña', password, { input: 'password', complete: 'current-password', max: 256 }),
        button('verify', label, () => confirm(false), { tone: danger ? 'danger' : 'primary', icon: danger ? 'trash' : 'check', submit: true, disabled }),
        ...(s.config?.google ? [button('verifyGoogle', googleLabel, () => confirm(true), { disabled })] : []),
      ]
    },
  }
}
