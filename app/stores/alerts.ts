import { defineStore } from 'pinia'
import { alertFailure } from '../lib/alert-failure'
import { recordBrowserEvent } from '../lib/diagnostics-log'
import { alertAction, alertDuration, alertSeverity, classifyAlert } from '../../shared/utils/alerts'
import type { AlertFailure, AlertOperation, AlertSeverity } from '../../shared/utils/alerts'

export interface AppAlert { severity: AlertSeverity; text: string; action?: { label: string; run: () => unknown } }

/** The only alert on screen: a newer one replaces it and a repeated one restarts its time. */
export const useAlertsStore = defineStore('alerts', () => {
  const { t } = useI18n()
  const current = shallowRef<AppAlert | null>(null)
  let timer: ReturnType<typeof setTimeout> | undefined

  function resume() {
    clearTimeout(timer)
    const alert = current.value
    const duration = alert && alertDuration(alert.severity, !!alert.action)
    if (duration) timer = setTimeout(dismiss, duration)
  }
  /** Reading or reaching the alert with the pointer or the keyboard holds it. */
  function hold() { clearTimeout(timer) }
  function dismiss() { clearTimeout(timer); current.value = null }
  function show(alert: AppAlert) { current.value = alert; resume() }
  function notify(severity: AlertSeverity, text: string) { show({ severity, text }) }

  /** Technical detail of a failure as its reason; the detail itself is never shown. */
  function reasonOf(error: unknown) {
    return classifyAlert(alertFailure(error, { online: navigator.onLine, connected: useLibraryStore().connected }))
  }
  function describe(operation: AlertOperation, failure: AlertFailure) {
    return `${t(`alerts.operations.${operation}`)}. ${t(`alerts.reasons.${classifyAlert(failure)}`)}`
  }
  /** Text for screens that already show the failure in place, with their own retry button. */
  function explain(error: unknown, operation: AlertOperation) {
    return `${t(`alerts.operations.${operation}`)}. ${t(`alerts.reasons.${reasonOf(error)}`)}`
  }
  /** `retry` repeats the same operation; it is offered only when the reason says it can help. */
  function fail(error: unknown, operation: AlertOperation, retry?: () => unknown, title = t(`alerts.operations.${operation}`)) {
    const reason = reasonOf(error), action = alertAction(reason)
    // The alert hides the technical detail; the log keeps it for bug reports.
    recordBrowserEvent('E', 'Alert', `${operation} ${reason} ${error instanceof Error ? `${error.name}: ${error.message}` : String(error)}`)
    show({ severity: alertSeverity(reason), text: `${title}. ${t(`alerts.reasons.${reason}`)}`,
      ...(retry && action !== 'none' ? { action: { label: t(action === 'retry' ? 'common.retry' : 'common.refresh'), run: retry } } : {}) })
  }
  function act() {
    const action = current.value?.action
    dismiss()
    void action?.run()
  }
  return { current, notify, fail, explain, describe, dismiss, act, hold, resume }
})
