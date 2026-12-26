<script setup lang="ts">
const releaseLabel = useReleaseLabel()
import {
  CONTACT_ADDRESS, CONTACT_AREAS, CONTACT_FREQUENCIES, contactMailto, contactMessage, contactReport, contactSubject, recentErrors, redactReport, tailLog,
  type ContactArea, type ContactKind, type ContactLine,
} from '../../shared/utils/contact-report'
import { browserLog } from '../lib/diagnostics-log'

const props = defineProps<{ kind: ContactKind }>()

const { t, locale } = useI18n()
const release = useRuntimeConfig().public.release
const appearance = useAppearanceStore()
const standalone = useMediaQuery('(display-mode: standalone)')
const phone = usePhone()

const areas = Object.keys(CONTACT_AREAS) as ContactArea[]
const bug = computed(() => props.kind === 'bug')
const area = ref<ContactArea>('other')
const main = ref('')
const detail = ref('')
const frequency = ref('')
const includeLogs = ref(true)
const missing = ref(false)
const mainField = ref<HTMLTextAreaElement>()
const previewOpen = ref(false)
const status = ref('')
const failed = ref(false)

const server = ref<{ system: string, log: string }>()
const collected = props.kind === 'bug'
  ? $fetch<{ system: string, log: string }>('/api/diagnostics', { timeout: 3000, retry: 0 }).then(value => { server.value = value }).catch(() => {})
  : Promise.resolve()

const stamp = new Date().toISOString().slice(0, 19).replace(/[-:]/g, '').replace('T', '-')
const fileName = `openfy-reporte-${stamp}.txt`

/** One object feeds the preview, the file and the email, so what is shown is what is sent. */
const prepared = computed(() => {
  const platform = standalone.value ? 'PWA' : 'Web'
  const subject = contactSubject(props.kind, area.value, platform, releaseLabel(), String(release.build))
  const message = contactMessage(bug.value
    ? [[t('settings.contact.what'), main.value], [t('settings.contact.steps'), detail.value],
        [t('settings.contact.frequency'), frequency.value && t(`settings.contact.frequencies.${frequency.value}`)]]
    : [[t('settings.contact.idea'), main.value], [t('settings.contact.purpose'), detail.value]])
  const tech = (key: string, value: string): ContactLine => [t(`settings.contact.tech.${key}`), value]
  const technical = [tech('app', `${releaseLabel()} (${release.build})`), tech('platform', platform)]
  if (bug.value) technical.push(
    tech('browser', navigator.userAgent),
    tech('screen', `${innerWidth} × ${innerHeight} @${devicePixelRatio}`),
    tech('theme', `${appearance.theme} · ${appearance.themeMode}`),
    tech('language', locale.value),
    tech('network', t(`settings.contact.network.${navigator.onLine ? 'online' : 'offline'}`)),
    tech('server', server.value?.system ?? t('settings.contact.network.offline')),
  )
  const logs: ContactLine[] = bug.value && includeLogs.value
    ? [[t('settings.contact.logTitles.events'), tailLog(redactReport(browserLog()))], [t('settings.contact.logTitles.server'), tailLog(server.value?.log ?? '')]]
    : []
  const errors = logs.flatMap(([, text]) => recentErrors(text))
  const attach = logs.length > 0 || contactMailto(subject, message, technical, []).truncated
  return { subject, message, technical, errors, attach, report: contactReport(subject, message, technical, logs) }
})

function save(file: File) {
  const url = URL.createObjectURL(file)
  const anchor = document.createElement('a')
  anchor.href = url; anchor.download = file.name; anchor.click()
  setTimeout(() => URL.revokeObjectURL(url), 30000)
}

/** Cancelable, so a test can read the draft without opening an email app. */
function openMail(url: string) {
  if (dispatchEvent(new CustomEvent('openfy:mail', { detail: url, cancelable: true }))) location.href = url
}

async function submit() {
  missing.value = !main.value.trim()
  if (missing.value) { mainField.value?.focus(); return }
  failed.value = false
  await collected
  const { subject, message, technical, errors, attach, report } = prepared.value
  if (!attach) {
    openMail(contactMailto(subject, message, technical, errors).url)
    status.value = t('settings.contact.prepared')
    return
  }
  const file = new File([report], fileName, { type: 'text/plain' })
  if (phone.value && navigator.canShare?.({ files: [file] })) {
    status.value = t('settings.contact.shareHint', { address: CONTACT_ADDRESS })
    try { await navigator.share({ files: [file], title: subject, text: `${subject}\n\n${message}` }); return }
    catch (error) { if ((error as Error).name === 'AbortError') return }
  }
  try {
    save(file)
    const note = t('settings.contact.attachNote', { file: fileName })
    openMail(contactMailto(subject, `${note}\n\n${message}`, technical, errors).url)
    status.value = t('settings.contact.attach', { file: fileName })
  } catch { failed.value = true; status.value = t('settings.contact.prepareFailed') }
}

async function preview() { await collected; previewOpen.value = true }

async function copyAddress() {
  try { await navigator.clipboard.writeText(CONTACT_ADDRESS); status.value = t('settings.contact.copied') } catch { /* The address stays selectable. */ }
}
</script>

<template>
  <form class="settings-panel contact-form" novalidate @submit.prevent="submit">
    <p class="contact-intro">{{ t(bug ? 'settings.contact.reportIntro' : 'settings.contact.ideaIntro') }}</p>
    <label v-if="bug" class="contact-field">
      <span>{{ t('settings.contact.area') }}</span>
      <select v-model="area"><option v-for="id in areas" :key="id" :value="id">{{ t(`settings.contact.areas.${id}`) }}</option></select>
    </label>
    <label class="contact-field">
      <span>{{ t(bug ? 'settings.contact.what' : 'settings.contact.idea') }}</span>
      <textarea
        ref="mainField" v-model="main" rows="4" maxlength="4000" required :aria-invalid="missing" :aria-describedby="missing ? 'contact-missing' : undefined"
        :placeholder="t(bug ? 'settings.contact.whatPlaceholder' : 'settings.contact.ideaPlaceholder')" @input="missing = false"
      ></textarea>
    </label>
    <p v-if="missing" id="contact-missing" class="contact-error" role="alert">{{ t('settings.contact.required') }}</p>
    <label class="contact-field">
      <span>{{ t(bug ? 'settings.contact.steps' : 'settings.contact.purpose') }}</span>
      <textarea v-model="detail" rows="3" maxlength="4000" :placeholder="t(bug ? 'settings.contact.stepsPlaceholder' : 'settings.contact.purposePlaceholder')"></textarea>
    </label>
    <label v-if="bug" class="contact-field">
      <span>{{ t('settings.contact.frequency') }}</span>
      <select v-model="frequency">
        <option value="">{{ t('settings.contact.unset') }}</option>
        <option v-for="id in CONTACT_FREQUENCIES" :key="id" :value="id">{{ t(`settings.contact.frequencies.${id}`) }}</option>
      </select>
    </label>
    <div v-if="bug" class="setting-row">
      <div>
        <h3>{{ t('settings.contact.logs') }}</h3>
        <p id="contact-logs-description">{{ t('settings.contact.logsDescription') }}</p>
      </div>
      <label class="switch"><input v-model="includeLogs" type="checkbox" switch :aria-label="t('settings.contact.logs')" aria-describedby="contact-logs-description"><span></span></label>
    </div>
    <div class="contact-actions">
      <button type="submit" class="button primary"><OIcon name="mail" :size="17" />{{ t('settings.contact.open') }}</button>
      <button type="button" class="button subtle" @click="preview">{{ t('settings.contact.preview') }}</button>
    </div>
    <p v-if="status" class="contact-status" :class="{ 'contact-error': failed }" role="status">{{ status }}</p>
    <p class="contact-address">
      <span>{{ CONTACT_ADDRESS }}</span>
      <button type="button" class="button subtle" @click="copyAddress">{{ t('settings.contact.copyAddress') }}</button>
    </p>
    <AppDialog :open="previewOpen" :title="t('settings.contact.previewTitle')" @close="previewOpen = false">
      <pre class="contact-preview" tabindex="0">{{ prepared.report }}</pre>
    </AppDialog>
  </form>
</template>

<style scoped>
.contact-form { display: flex; flex-direction: column; gap: 18px; }
.contact-intro, .contact-status { margin: 0; color: var(--text-muted); line-height: 1.5; max-width: 65ch; }
.contact-field { display: flex; flex-direction: column; gap: 8px; font-size: 13px; font-weight: 600; color: var(--text-strong); }
.contact-field :is(textarea, select) {
  width: 100%; min-height: 44px; padding: 11px 13px; font: inherit; font-size: 14px; font-weight: 400; color: var(--text-strong);
  background: color-mix(in srgb, var(--overlay) 5%, transparent); border: 1px solid color-mix(in srgb, var(--overlay) 18%, transparent); border-radius: 12px;
}
.contact-field textarea { resize: vertical; line-height: 1.5; }
.contact-field option { color: initial; }
.contact-field :is(textarea, select):focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
.contact-field textarea[aria-invalid="true"] { border-color: var(--danger, #f87171); }
.contact-error { margin: -8px 0 0; font-size: 13px; color: var(--danger, #f87171); }
.contact-actions { display: flex; flex-wrap: wrap; gap: 10px; }
.contact-address { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; margin: 0; font-size: 13px; color: var(--text-muted); user-select: text; }
.contact-preview { margin: 0; max-height: 60dvh; overflow: auto; font-size: 12px; line-height: 1.5; white-space: pre-wrap; overflow-wrap: anywhere; user-select: text; }
</style>
