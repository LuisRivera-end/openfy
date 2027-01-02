import { effectScope, watch, type Ref } from 'vue'
import type { Frames } from '../../client/media'

// A form owns its rules and describes what to show. WinUI, Compose and SwiftUI draw each node with
// their own controls, so the four apps share behaviour without sharing a page.
export type Icon = 'back'|'next'|'retry'|'lock'|'globe'|'mail'|'check'|'close'|'search'|'share'|'copy'|'play'|'stop'|'trash'|'camera'|'image'|'eye'|'heart'|'music'|'plus'|'reset'|'up'|'down'|'qr'|'flag'|'bookmark'|'shuffle'|'edit'|'download'|'logout'
export type Tone = 'primary'|'outline'|'link'|'danger'
type Handler = (value: unknown) => unknown
/** A small button inside a row or in a group of them. */
export interface Action { key: string, label: string, icon?: Icon, tone?: 'primary'|'danger', disabled?: boolean, run?: Handler }
/** A face that the app asks for with `media`, like the ones in the lists of people. */
export interface Face { owner: string, name: string, avatar?: string, color?: string }
interface Base { key: string, run?: Handler, disabled?: boolean }
export type Node =
  | Base & { kind: 'text', text: string, style: 'body'|'hint'|'note'|'heading'|'error', live?: boolean }
  | Base & { kind: 'button', label: string, tone: Tone, icon?: Icon, submit?: boolean }
  | Base & { kind: 'field', label: string, value: string, seq: number, input: 'text'|'email'|'password'|'handle'|'multiline'|'search',
      placeholder?: string, max?: number, complete?: 'email'|'username'|'current-password'|'new-password' }
  | Base & { kind: 'toggle', label: string, value: boolean }
  | Base & { kind: 'select', label: string, value: string, options: Option[], segmented?: boolean }
  | Base & { kind: 'details', label: string, text: string }
  | Base & { kind: 'progress', label: string }
  // Banner and picture of an account. Editable ones answer 'avatar' or 'banner'.
  | Base & { kind: 'portrait', owner: string, name: string, avatar?: string, banner?: string, color?: string, only?: 'avatar'|'banner' }
  // The app holds the chosen file, its gestures and the encoder. The label belongs to the button that encodes.
  | Base & { kind: 'crop', label: string, media: 'avatar'|'banner' }
  | Base & { kind: 'row', label: string, detail?: string, art?: string[], icon?: Icon, end?: Icon, fixed?: boolean, face?: Face, actions?: Action[] }
  | Base & { kind: 'actions', items: Action[] }
  // Text to copy by hand: a recovery code, an invitation or a link.
  | Base & { kind: 'code', label: string, text: string }
  // `bits` has size * size characters, one per module, without the quiet zone.
  | Base & { kind: 'qr', label: string, size: number, bits: string }
  | Base & { kind: 'cover', text: string, detail: string, art: string[] }
  | Base & { kind: 'slider', label: string, value: number, min: number, max: number, step: number }
  | Base & { kind: 'color', label: string, value: string }
  // A window of `length` seconds over `duration`. Dragging answers { start, held }.
  | Base & { kind: 'clip', label: string, value: number, max: number, length: number, duration: number, elapsed?: number, shown: string }
export interface Option { value: string, label: string, icon?: Icon }
/** A dialog over the form. Its keys must differ from those of the form. */
export interface Sheet { key: string, title: string, locked?: boolean, nodes: Node[] }
export interface View { title: string, back: string, busy: boolean, nodes: Node[], sheet?: Sheet }
/** `event` takes what the app reports without a control: a chosen file, an encoded picture. `back` also dismisses the sheet. */
export interface Form { view(): View, back(): void, event?(name: string, value: unknown): unknown,
  /** Pictures that do not belong to the visible profile or list. */
  media?(owner: string, id: string, kind: 'avatar'|'banner'): Promise<Frames | undefined>, dispose?(): void }
export interface FormPacket { key: string, seq?: number, value?: unknown }

type Extra<K extends Node['kind']> = Partial<Omit<Extract<Node, { kind: K }>, 'kind'|'key'|'run'>>
export const text = (key: string, value: string, style: 'body'|'hint'|'note'|'heading'|'error' = 'body', extra: Extra<'text'> = {}): Node =>
  ({ kind: 'text', key, text: value, style, ...extra })
export const button = (key: string, label: string, run: () => unknown, extra: Extra<'button'> = {}): Node =>
  ({ kind: 'button', key, label, tone: 'outline', run, ...extra })
export const toggle = (key: string, label: string, model: Ref<boolean>, extra: Extra<'toggle'> = {}): Node =>
  ({ kind: 'toggle', key, label, value: model.value, run: v => { if (typeof v === 'boolean') model.value = v }, ...extra })
export const field = (key: string, label: string, model: Ref<string>, extra: Extra<'field'> = {}): Node =>
  ({ kind: 'field', key, label, value: model.value, seq: 0, input: 'text', ...extra,
    run: v => { if (typeof v === 'string') model.value = extra.max ? v.slice(0, extra.max) : v } })
export const slider = (key: string, label: string, model: Ref<number>, min: number, max: number, step: number, extra: Extra<'slider'> = {}): Node =>
  ({ kind: 'slider', key, label, value: model.value, min, max, step, ...extra,
    run: v => { if (typeof v === 'number' && Number.isFinite(v)) model.value = Math.min(max, Math.max(min, min + Math.round((v - min) / step) * step)) } })
export const row = (key: string, label: string, run: () => unknown, extra: Extra<'row'> = {}): Node => ({ kind: 'row', key, label, run, ...extra })
export const actions = (key: string, items: (Action | false | undefined)[]): Node => ({ kind: 'actions', key, items: items.filter(item => !!item) })
export const select = <T extends string>(key: string, label: string, model: Ref<T>, options: (Option & { value: T })[], extra: Extra<'select'> = {}): Node =>
  ({ kind: 'select', key, label, value: model.value, options, ...extra,
    run: v => { if (options.some(o => o.value === v)) model.value = v as T } })

/** Publishes a form while it is open. Returns the receiver of native input and the way to close it. */
export function openForm(create: () => Form, publish: (view: object) => void, failed: (error: unknown) => void) {
  const scope = effectScope()
  let form!: Form, closed = false
  let handlers = new Map<string, Pick<Node, 'run'|'disabled'> & { kind?: string }>()
  const seen = new Map<string, number>()
  function describe() {
    const view = form.view()
    const next: typeof handlers = new Map()
    const claim = (item: Node | Action) => {
      if (next.has(item.key)) throw Error('Repeated form key: ' + item.key)
      next.set(item.key, item)
    }
    const show = (node: Node) => {
      claim(node)
      if (node.kind === 'actions') node.items.forEach(claim)
      if (node.kind === 'row') node.actions?.forEach(claim)
      const { run, ...shown } = node
      // The echo tells the native field whether this value already includes its last keystroke.
      if (shown.kind === 'row' && !run) return { ...shown, fixed: true }
      if (shown.kind !== 'field') return shown
      const field = { ...shown, seq: seen.get(node.key) ?? 0 }
      // A secret never travels back. Without a value the control keeps its own text; an empty one clears it.
      if (field.input === 'password' && field.value) return { ...field, value: undefined }
      return field
    }
    const nodes = view.nodes.map(show)
    const sheet = view.sheet && { ...view.sheet, nodes: view.sheet.nodes.map(show) }
    handlers = next
    return JSON.stringify({ title: view.title, back: view.back, busy: view.busy, nodes, sheet })
  }
  function call(fn: () => unknown) {
    try { void Promise.resolve(fn()).catch(failed) } catch (error) { failed(error) }
  }
  let sent = ''
  function send() {
    if (closed) return
    const value = describe()
    if (value === sent) return
    sent = value
    publish(JSON.parse(value))
  }
  scope.run(() => {
    form = create()
    watch(describe, send, { flush: 'post' })
  })
  send()
  return {
    receive({ key, seq, value }: FormPacket) {
      if (closed) return
      // The close button of a dialog only reaches forms that have no events of their own as a step back.
      if (key === '@dismiss' && !form.event) { if (form.view().sheet) call(() => form.back()); send(); return }
      if (key.startsWith('@')) { call(() => form.event?.(key.slice(1), value)); send(); return }
      // Describe first: two taps can arrive before the scheduler has published the disabled button.
      describe()
      const node = handlers.get(key)
      if (!node?.run || node.disabled) return
      if (node.kind === 'field' && typeof seq === 'number') seen.set(key, seq)
      call(() => node.run!(value))
      send()
    },
    media: (owner: string, id: string, kind: 'avatar'|'banner') => closed ? undefined : form.media?.(owner, id, kind),
    back() { if (!closed) { call(() => form.back()); send() } },
    close() {
      if (closed) return
      closed = true
      form.dispose?.()
      scope.stop()
      handlers.clear()
    },
  }
}
export type OpenForm = ReturnType<typeof openForm>
