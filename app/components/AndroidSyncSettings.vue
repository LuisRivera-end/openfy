<script setup lang="ts">
import type { PairingInfo, SyncDeviceInfo } from '../../shared/types/sync'
import AppDialog from './AppDialog.vue'

const QUIET_ZONE = 4
const POLL_INTERVAL_MS = 2000

const { t, locale } = useI18n()

const devices = ref<SyncDeviceInfo[]>([])
const loadingDevices = ref(true)
const devicesError = ref<string | null>(null)

const pairing = ref<PairingInfo | null>(null)
const generating = ref(false)
const pairingError = ref<'unavailable' | 'loopback' | 'other' | null>(null)
const pairingErrorMessage = ref('')

const choiceDevice = ref<SyncDeviceInfo | null>(null)
const shownChoiceDevice = ref<SyncDeviceInfo | null>(null)
const savingChoice = ref(false)
const choiceError = ref('')
const choiceJointBtn = ref<HTMLButtonElement>()

const revokeDevice = ref<SyncDeviceInfo | null>(null)
const shownRevokeDevice = ref<SyncDeviceInfo | null>(null)
const revoking = ref(false)
const revokeError = ref('')
const revokeCancelBtn = ref<HTMLButtonElement>()

const statusMessage = ref('')
const updatingIds = ref(new Set<string>())
const dismissedChoiceIds = new Set<string>()
let knownIdsBeforePairing = new Set<string>()

let pollTimer: ReturnType<typeof setInterval> | undefined
let expiryTimer: ReturnType<typeof setTimeout> | undefined
let pollingInFlight = false
const pairingExpired = ref(false)

interface QrRect {
  x: number
  y: number
  width: number
}

const qrViewBoxSize = computed(() => (pairing.value ? pairing.value.qr.size + QUIET_ZONE * 2 : 0))

// Group contiguous dark modules per row so crispEdges SVG stays compact without subpixel seams.
const qrRects = computed<QrRect[]>(() => {
  const qr = pairing.value?.qr
  if (!qr || qr.size <= 0) return []
  const { size, modules } = qr
  const rects: QrRect[] = []
  for (let row = 0; row < size; row++) {
    let col = 0
    while (col < size) {
      if (modules[row * size + col] === '1') {
        const start = col
        while (col < size && modules[row * size + col] === '1') col++
        rects.push({ x: start + QUIET_ZONE, y: row + QUIET_ZONE, width: col - start })
      } else {
        col++
      }
    }
  }
  return rects
})

const manualAddressText = computed(() => {
  const lan = pairing.value?.lan
  if (!lan?.ips?.length) return ''
  return t('lanSync.manualAddress', { address: `${lan.ips[0]}:${lan.port}` })
})

const expiresAtText = computed(() => {
  if (!pairing.value) return ''
  return t('lanSync.expiresAt', { time: formatLocalTime(pairing.value.expiresAt) })
})

watch(choiceDevice, async (device) => {
  if (device) {
    shownChoiceDevice.value = device
    choiceError.value = ''
    await nextTick()
    choiceJointBtn.value?.focus({ preventScroll: true })
  }
}, { immediate: true })

watch(revokeDevice, async (device) => {
  if (device) {
    shownRevokeDevice.value = device
    revokeError.value = ''
    await nextTick()
    revokeCancelBtn.value?.focus({ preventScroll: true })
  }
}, { immediate: true })

function formatLocalTime(timestamp: number): string {
  return new Intl.DateTimeFormat(locale.value, { hour: '2-digit', minute: '2-digit' }).format(new Date(timestamp))
}

function formatDateTime(timestamp: number): string {
  return new Intl.DateTimeFormat(locale.value, { dateStyle: 'short', timeStyle: 'short' }).format(new Date(timestamp))
}

function readHttpError(error: unknown): { status: number; message: string } {
  if (!error || typeof error !== 'object') return { status: 0, message: '' }
  const err = error as {
    statusCode?: number
    status?: number
    response?: { status?: number }
    data?: { message?: string }
    statusMessage?: string
    message?: string
  }
  const status = err.statusCode ?? err.status ?? err.response?.status ?? 0
  const message = err.data?.message || err.message || err.statusMessage || ''
  return { status, message }
}

function classifySyncError(error: unknown): { kind: 'unavailable' | 'loopback' | 'other'; message: string } {
  const { status, message } = readHttpError(error)
  if (status === 503 || message.includes(t('errors.syncLanUnavailable'))) {
    return { kind: 'unavailable', message: t('lanSync.unavailable') }
  }
  if (status === 403 || message.includes(t('errors.syncLoopbackOnly'))) {
    return { kind: 'loopback', message: t('lanSync.loopbackOnly') }
  }
  return { kind: 'other', message: useAlertsStore().explain(error, 'sync') }
}

function upsertDevice(updated: SyncDeviceInfo) {
  const index = devices.value.findIndex(item => item.id === updated.id)
  if (index >= 0) {
    devices.value[index] = updated
  } else {
    devices.value.unshift(updated)
  }
}

function stopPolling() {
  if (pollTimer !== undefined) {
    clearInterval(pollTimer)
    pollTimer = undefined
  }
  if (expiryTimer !== undefined) {
    clearTimeout(expiryTimer)
    expiryTimer = undefined
  }
}

// Stops polling and expiry checks and clears the QR card (used when the pairing ends).
function endPairing() {
  stopPolling()
  pairing.value = null
  pairingExpired.value = false
}

function expirePairing() {
  stopPolling()
  pairingExpired.value = true
}

function isPairingExpired(info: PairingInfo): boolean {
  return Date.now() >= info.expiresAt
}

function startPolling(info: PairingInfo) {
  stopPolling()
  pairingExpired.value = false
  pollTimer = setInterval(() => {
    void pollDevices()
  }, POLL_INTERVAL_MS)
  expiryTimer = setTimeout(expirePairing, Math.max(0, info.expiresAt - Date.now()))
}

async function fetchDevices(): Promise<SyncDeviceInfo[]> {
  const response = await $fetch<{ devices: SyncDeviceInfo[] }>('/api/sync/devices', {
    retry: 0,
    cache: 'no-store',
  })
  return response.devices
}

async function loadDevices() {
  loadingDevices.value = true
  devicesError.value = null
  try {
    const list = await fetchDevices()
    devices.value = list
    const pendingChoice = list.find(item => item.telemetryConfirmedAt === 0 && !dismissedChoiceIds.has(item.id))
    if (pendingChoice && !choiceDevice.value) {
      choiceDevice.value = pendingChoice
    }
  } catch (error) {
    const classified = classifySyncError(error)
    devicesError.value = classified.message
  } finally {
    loadingDevices.value = false
  }
}

async function pollDevices() {
  if (!pairing.value || pairingExpired.value || pollingInFlight) return
  pollingInFlight = true
  try {
    const list = await fetchDevices()
    devices.value = list
    // Any device not known before this pairing started is the one that just paired,
    // even if the phone already answered the joint/separate choice.
    const newlyPaired = list.find(item => !knownIdsBeforePairing.has(item.id))
    if (newlyPaired) {
      endPairing()
      if (newlyPaired.telemetryConfirmedAt === 0 && !dismissedChoiceIds.has(newlyPaired.id)) {
        choiceDevice.value = newlyPaired
      }
    } else if (pairing.value && isPairingExpired(pairing.value)) {
      expirePairing()
    }
  } catch {
    // Keep polling silently while QR is shown unless user cancels or navigates away.
  } finally {
    pollingInFlight = false
  }
}

async function requestPairing() {
  if (generating.value) return
  generating.value = true
  pairingError.value = null
  pairingErrorMessage.value = ''
  statusMessage.value = ''
  knownIdsBeforePairing = new Set(devices.value.map(item => item.id))

  try {
    const info = await $fetch<PairingInfo>('/api/sync/pairing', {
      method: 'POST',
      retry: 0,
    })
    if (!info.lan?.available) {
      endPairing()
      pairingError.value = 'unavailable'
      return
    }
    pairing.value = info
    startPolling(info)
  } catch (error) {
    endPairing()
    const classified = classifySyncError(error)
    pairingError.value = classified.kind
    pairingErrorMessage.value = classified.message
  } finally {
    generating.value = false
  }
}

async function patchDevice(
  deviceId: string,
  patch: { syncLibrary?: boolean; syncTelemetry?: boolean },
): Promise<SyncDeviceInfo | null> {
  if (updatingIds.value.has(deviceId)) return null
  const nextSet = new Set(updatingIds.value)
  nextSet.add(deviceId)
  updatingIds.value = nextSet
  try {
    const updated = await $fetch<SyncDeviceInfo>(`/api/sync/devices/${encodeURIComponent(deviceId)}`, {
      method: 'PATCH',
      body: patch,
      retry: 0,
    })
    upsertDevice(updated)
    return updated
  } finally {
    const cleaned = new Set(updatingIds.value)
    cleaned.delete(deviceId)
    updatingIds.value = cleaned
  }
}

async function confirmTelemetryChoice(syncTelemetry: boolean) {
  const target = choiceDevice.value
  if (!target || savingChoice.value) return
  savingChoice.value = true
  choiceError.value = ''
  try {
    await patchDevice(target.id, { syncTelemetry })
    dismissedChoiceIds.delete(target.id)
    choiceDevice.value = null
  } catch (error) {
    choiceError.value = classifySyncError(error).message
  } finally {
    savingChoice.value = false
  }
}

function dismissChoice() {
  if (choiceDevice.value) {
    dismissedChoiceIds.add(choiceDevice.value.id)
  }
  choiceDevice.value = null
}

async function toggleSyncLibrary(device: SyncDeviceInfo, nextValue: boolean) {
  devicesError.value = null
  try {
    await patchDevice(device.id, { syncLibrary: nextValue })
  } catch (error) {
    devicesError.value = classifySyncError(error).message
  }
}

async function setTelemetryMode(device: SyncDeviceInfo, syncTelemetry: boolean) {
  if (device.syncTelemetry === syncTelemetry && device.telemetryConfirmedAt > 0) return
  devicesError.value = null
  try {
    await patchDevice(device.id, { syncTelemetry })
  } catch (error) {
    devicesError.value = classifySyncError(error).message
  }
}

function onTelemetryRadioKey(event: KeyboardEvent, device: SyncDeviceInfo, currentOptionIsJoint: boolean) {
  if (!['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(event.key) || event.altKey || event.ctrlKey || event.metaKey) return
  event.preventDefault()
  const nextJoint = !currentOptionIsJoint
  void setTelemetryMode(device, nextJoint)
  const group = (event.currentTarget as HTMLElement | null)?.closest('[role="radiogroup"]')
  const siblingIndex = nextJoint ? 0 : 1
  const sibling = group?.querySelectorAll<HTMLButtonElement>('[role="radio"]')[siblingIndex]
  sibling?.focus()
}

async function confirmRevoke() {
  const target = revokeDevice.value
  if (!target || revoking.value) return
  revoking.value = true
  revokeError.value = ''
  try {
    await $fetch(`/api/sync/devices/${encodeURIComponent(target.id)}`, {
      method: 'DELETE',
      retry: 0,
    })
    devices.value = devices.value.filter(item => item.id !== target.id)
    dismissedChoiceIds.delete(target.id)
    if (choiceDevice.value?.id === target.id) choiceDevice.value = null
    revokeDevice.value = null
    statusMessage.value = t('lanSync.revoked')
  } catch (error) {
    revokeError.value = classifySyncError(error).message
  } finally {
    revoking.value = false
  }
}

function trapDialogFocus(event: KeyboardEvent) {
  if (event.key !== 'Tab') return
  const dialog = event.currentTarget as HTMLElement | null
  if (!dialog) return
  const focusables = Array.from(
    dialog.querySelectorAll<HTMLElement>(
      'button:not([disabled]), [href], input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])',
    ),
  ).filter(el => el.offsetParent !== null || el === document.activeElement)
  if (!focusables.length) return
  const first = focusables[0]!
  const last = focusables[focusables.length - 1]!
  if (event.shiftKey) {
    if (document.activeElement === first || !dialog.contains(document.activeElement)) {
      event.preventDefault()
      last.focus()
    }
  } else if (document.activeElement === last || !dialog.contains(document.activeElement)) {
    event.preventDefault()
    first.focus()
  }
}

onMounted(() => {
  void loadDevices()
})

onBeforeUnmount(() => {
  stopPolling()
  pairing.value = null
})
</script>

<template>
  <section class="settings-panel android-sync" :aria-label="t('lanSync.title')">
    <p class="muted android-sync-desc">{{ t('lanSync.sectionDesc') }}</p>

    <div v-if="!pairing" class="pairing-idle">
      <button
        type="button"
        class="button primary pairing-trigger"
        :disabled="generating"
        @click="requestPairing"
      >
        {{ t('lanSync.linkPhone') }}
      </button>

      <p
        v-if="pairingError === 'unavailable'"
        class="sync-notice"
        role="status"
      >
        {{ t('lanSync.unavailable') }}
      </p>
      <p
        v-else-if="pairingError === 'loopback'"
        class="sync-notice is-error"
        role="alert"
      >
        {{ t('lanSync.loopbackOnly') }}
      </p>
      <p
        v-else-if="pairingError === 'other'"
        class="sync-notice is-error"
        role="alert"
      >
        {{ pairingErrorMessage }}
      </p>
    </div>

    <div v-else-if="pairingExpired" class="pairing-idle" data-testid="pairing-expired">
      <p class="sync-notice is-error" role="alert">{{ t('lanSync.codeInvalid') }}</p>
      <button
        type="button"
        class="button primary pairing-trigger"
        :disabled="generating"
        @click="requestPairing"
      >
        {{ t('lanSync.newCode') }}
      </button>
    </div>

    <div v-else class="pairing-card" data-testid="pairing-card">
      <div class="qr-frame">
        <svg
          class="qr-svg"
          role="img"
          :aria-label="t('lanSync.qrTitle')"
          :viewBox="`0 0 ${qrViewBoxSize} ${qrViewBoxSize}`"
          width="248"
          height="248"
          shape-rendering="crispEdges"
        >
          <rect x="0" y="0" :width="qrViewBoxSize" :height="qrViewBoxSize" fill="#ffffff" />
          <rect
            v-for="(rect, idx) in qrRects"
            :key="idx"
            :x="rect.x"
            :y="rect.y"
            :width="rect.width"
            height="1"
            fill="#09090b"
          />
        </svg>
      </div>

      <div class="pairing-details">
        <h3>{{ t('lanSync.qrTitle') }}</h3>
        <p class="muted">{{ t('lanSync.qrHint') }}</p>

        <div class="pairing-code-block">
          <span class="pairing-code-label">{{ t('lanSync.codeLabel') }}</span>
          <code class="pairing-code" data-testid="pairing-code">{{ pairing.code }}</code>
        </div>

        <dl class="pairing-meta">
          <div v-if="manualAddressText">
            <dd data-testid="manual-address">{{ manualAddressText }}</dd>
          </div>
          <div>
            <dd data-testid="expires-at">{{ expiresAtText }}</dd>
          </div>
        </dl>

        <div class="pairing-actions">
          <button
            type="button"
            class="button subtle"
            :disabled="generating"
            @click="requestPairing"
          >
            {{ t('lanSync.newCode') }}
          </button>
        </div>
      </div>
    </div>
  </section>

  <section class="settings-panel android-sync-devices" aria-labelledby="android-devices-heading">
    <h2 id="android-devices-heading">{{ t('lanSync.devicesTitle') }}</h2>

    <p v-if="statusMessage" class="sync-status" role="status">{{ statusMessage }}</p>
    <p v-if="devicesError" class="sync-notice is-error" role="alert">{{ devicesError }}</p>

    <p v-if="loadingDevices" class="muted">{{ t('common.loading') }}</p>
    <p v-else-if="!devices.length" class="muted empty-devices">{{ t('lanSync.noDevices') }}</p>

    <ul v-else class="device-list">
      <li v-for="device in devices" :key="device.id" class="device-card" :data-device-id="device.id">
        <div class="device-header">
          <div class="device-identity">
            <h3>{{ device.name }}</h3>
            <p class="device-seen">
              {{ device.lastSeen > 0 ? t('lanSync.lastSeen', { time: formatDateTime(device.lastSeen) }) : t('lanSync.neverSeen') }}
            </p>
          </div>
          <button
            type="button"
            class="button subtle revoke-button"
            :disabled="updatingIds.has(device.id)"
            @click="revokeDevice = device"
          >
            {{ t('lanSync.revoke') }}
          </button>
        </div>

        <div class="setting-row device-setting-row">
          <div>
            <h4 :id="`device-lib-label-${device.id}`">{{ t('lanSync.syncLibrary') }}</h4>
            <p :id="`device-lib-desc-${device.id}`">{{ t('lanSync.syncLibraryDesc') }}</p>
          </div>
          <label class="switch android-sync-switch">
            <input
              type="checkbox"
              switch
              role="switch"
              :checked="device.syncLibrary"
              :aria-checked="device.syncLibrary"
              :aria-busy="updatingIds.has(device.id) || undefined"
              :aria-labelledby="`device-lib-label-${device.id}`"
              :aria-describedby="`device-lib-desc-${device.id}`"
              @change="toggleSyncLibrary(device, ($event.target as HTMLInputElement).checked)"
            >
            <span aria-hidden="true" />
          </label>
        </div>

        <div class="setting-row device-setting-row">
          <div>
            <h4 :id="`device-tel-label-${device.id}`">{{ t('lanSync.syncTelemetry') }}</h4>
            <p :id="`device-tel-desc-${device.id}`">{{ t('lanSync.syncTelemetryDesc') }}</p>
          </div>
          <div
            class="theme-segmented android-sync-segmented"
            role="radiogroup"
            :aria-labelledby="`device-tel-label-${device.id}`"
            :aria-describedby="`device-tel-desc-${device.id}`"
          >
            <button
              type="button"
              role="radio"
              :aria-checked="device.syncTelemetry"
              :tabindex="device.syncTelemetry ? 0 : -1"
              :aria-busy="updatingIds.has(device.id) || undefined"
              @click="setTelemetryMode(device, true)"
              @keydown="onTelemetryRadioKey($event, device, true)"
            >
              {{ t('lanSync.syncTelemetryJoint') }}
            </button>
            <button
              type="button"
              role="radio"
              :aria-checked="!device.syncTelemetry"
              :tabindex="!device.syncTelemetry ? 0 : -1"
              :aria-busy="updatingIds.has(device.id) || undefined"
              @click="setTelemetryMode(device, false)"
              @keydown="onTelemetryRadioKey($event, device, false)"
            >
              {{ t('lanSync.syncTelemetrySeparate') }}
            </button>
          </div>
        </div>
      </li>
    </ul>
  </section>

  <AppDialog
    :open="!!choiceDevice"
    :title="t('lanSync.choiceTitle')"
    class="android-sync-dialog"
    @close="dismissChoice"
    @keydown="trapDialogFocus"
  >
    <p v-if="shownChoiceDevice" class="muted dialog-intro">
      {{ t('lanSync.choiceBody', { device: shownChoiceDevice.name }) }}
    </p>

    <div class="choice-options">
      <button
        ref="choiceJointBtn"
        type="button"
        class="choice-card"
        :disabled="savingChoice"
        @click="confirmTelemetryChoice(true)"
      >
        <span class="choice-card-icon" aria-hidden="true"><OIcon name="clock" :size="20" /></span>
        <span class="choice-card-copy">
          <strong>{{ t('lanSync.choiceJoint') }}</strong>
          <span>{{ t('lanSync.choiceJointDesc') }}</span>
        </span>
      </button>

      <button
        type="button"
        class="choice-card"
        :disabled="savingChoice"
        @click="confirmTelemetryChoice(false)"
      >
        <span class="choice-card-icon" aria-hidden="true"><OIcon name="smartphone" :size="20" /></span>
        <span class="choice-card-copy">
          <strong>{{ t('lanSync.choiceSeparate') }}</strong>
          <span>{{ t('lanSync.choiceSeparateDesc') }}</span>
        </span>
      </button>
    </div>

    <p v-if="choiceError" class="sync-notice is-error" role="alert">{{ choiceError }}</p>
  </AppDialog>

  <AppDialog
    :open="!!revokeDevice"
    :title="t('lanSync.revoke')"
    :subtitle="shownRevokeDevice?.name"
    class="android-sync-dialog"
    @close="revokeDevice = null"
    @keydown="trapDialogFocus"
  >
    <p class="muted dialog-intro">{{ t('desktop.settings.linkedPhonesDesc') }}</p>
    <p v-if="revokeError" class="sync-notice is-error" role="alert">{{ revokeError }}</p>
    <div class="dialog-actions">
      <button
        ref="revokeCancelBtn"
        type="button"
        class="button subtle"
        :disabled="revoking"
        @click="revokeDevice = null"
      >
        {{ t('common.cancel') }}
      </button>
      <button
        type="button"
        class="button danger"
        :disabled="revoking"
        @click="confirmRevoke"
      >
        {{ t('lanSync.revoke') }}
      </button>
    </div>
  </AppDialog>
</template>

<style scoped>
.android-sync.settings-panel > h2,
.android-sync-devices.settings-panel > h2 {
  margin-bottom: 8px;
}

.android-sync-desc {
  margin-bottom: 20px;
  max-width: 65ch;
}

.pairing-idle {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 14px;
}

.pairing-trigger,
.pairing-actions .button,
.revoke-button,
.dialog-actions .button {
  min-height: 44px;
  min-width: 44px;
}

.pairing-card {
  display: grid;
  grid-template-columns: auto minmax(0, 1fr);
  align-items: start;
  gap: 24px;
  padding: 20px;
  border-radius: 14px;
  background: var(--raised);
  border: 1px solid var(--line);
}

.qr-frame {
  display: inline-flex;
  padding: 8px;
  border-radius: 12px;
  background: #ffffff;
  border: 1px solid var(--line);
  flex-shrink: 0;
}

.qr-svg {
  display: block;
  width: 248px;
  height: 248px;
}

.pairing-details {
  display: flex;
  flex-direction: column;
  gap: 12px;
  min-width: 0;
}

.pairing-details h3 {
  font-size: 16px;
  font-weight: 700;
  color: var(--text-strong);
}

.pairing-code-block {
  display: flex;
  flex-direction: column;
  gap: 4px;
  padding: 12px 16px;
  border-radius: 10px;
  background: var(--surface);
  border: 1px solid var(--line);
  align-self: flex-start;
}

.pairing-code-label {
  font-size: 12px;
  color: var(--text-muted);
}

.pairing-code {
  font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  font-size: clamp(24px, 3vw, 30px);
  font-weight: 750;
  letter-spacing: 0.14em;
  color: var(--text-strong);
  user-select: all;
  line-height: 1.2;
}

.pairing-meta {
  display: flex;
  flex-direction: column;
  gap: 4px;
  margin: 0;
  font-size: 13px;
  color: var(--text-muted);
}

.pairing-meta dd {
  margin: 0;
  overflow-wrap: anywhere;
}

.pairing-actions {
  display: flex;
  flex-wrap: wrap;
  gap: 10px;
  margin-top: 4px;
}

.sync-notice {
  margin: 0;
  padding: 12px 14px;
  border-radius: 10px;
  background: var(--raised);
  border: 1px solid var(--line);
  color: var(--text);
  font-size: 13px;
  line-height: 1.5;
  max-width: 60ch;
}

.sync-notice.is-error {
  border-color: var(--danger);
  color: var(--text-strong);
}

.sync-status {
  margin-bottom: 12px;
  font-size: 13px;
  color: var(--accent);
  font-weight: 600;
}

.empty-devices {
  padding: 8px 0;
}

.device-list {
  list-style: none;
  margin: 12px 0 0;
  padding: 0;
  display: flex;
  flex-direction: column;
  gap: 14px;
}

.device-card {
  padding: 18px 20px;
  border-radius: 14px;
  background: var(--raised);
  border: 1px solid var(--line);
}

.device-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
  padding-bottom: 12px;
  border-bottom: 1px solid var(--line);
  flex-wrap: wrap;
}

.device-identity {
  min-width: 0;
  flex: 1 1 180px;
}

.device-identity h3 {
  font-size: 15px;
  font-weight: 700;
  color: var(--text-strong);
  overflow-wrap: anywhere;
}

.device-seen {
  margin-top: 4px;
  font-size: 12px;
  color: var(--text-muted);
}

.device-setting-row {
  padding: 14px 0;
  gap: 12px 20px;
}

.device-setting-row:last-child {
  padding-bottom: 2px;
}

.device-setting-row h4 {
  margin: 0;
  font-size: 13px;
  font-weight: 650;
  color: var(--text-strong);
}

.device-setting-row p {
  margin-top: 5px;
  color: var(--text-muted);
  font-size: 12px;
  max-width: 48ch;
  line-height: 1.55;
}

.android-sync-switch {
  flex: none;
  min-width: 44px;
  min-height: 44px;
  justify-content: center;
}

.android-sync-switch input {
  position: absolute;
  z-index: 1;
  inset: 0;
  width: 100%;
  height: 100%;
  margin: 0;
  cursor: pointer;
}

.android-sync-switch span {
  pointer-events: none;
}

.android-sync-switch input:disabled {
  cursor: not-allowed;
}

.android-sync-switch input:disabled + span {
  opacity: 0.45;
}

.android-sync-segmented {
  background: var(--surface);
}

.dialog-intro {
  margin-bottom: 16px;
  line-height: 1.55;
}

.choice-options {
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.choice-card {
  display: flex;
  flex-direction: row;
  align-items: flex-start;
  gap: 12px;
  width: 100%;
  min-height: 44px;
  padding: 14px 16px;
  border-radius: 12px;
  text-align: left;
  background: var(--raised);
  border: 1px solid var(--line);
  color: var(--text);
  transition: background-color 0.16s ease, border-color 0.16s ease;
}

.choice-card-icon {
  flex: none;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  color: var(--accent);
  margin-top: 2px;
}

.choice-card-copy {
  display: flex;
  flex-direction: column;
  gap: 4px;
  min-width: 0;
}

.choice-card-copy strong {
  font-size: 14px;
  font-weight: 700;
  color: var(--text-strong);
}

.choice-card-copy span {
  font-size: 12px;
  line-height: 1.5;
  color: var(--text-muted);
}

@media (hover: hover) {
  .choice-card:hover:not(:disabled) {
    background: var(--raised-alt);
    border-color: var(--accent);
  }
}

.choice-card:focus-visible {
  outline: 2px solid var(--focus);
  outline-offset: 2px;
}

:root.reduce-motion .choice-card,
:root.reduce-motion .android-sync-switch span,
:root.reduce-motion .android-sync-switch span::before {
  transition: none;
}

@media (prefers-reduced-motion: reduce) {
  .choice-card,
  .android-sync-switch span,
  .android-sync-switch span::before {
    transition: none;
  }
}

@media (max-width: 680px) {
  .pairing-card {
    grid-template-columns: 1fr;
    justify-items: start;
    padding: 16px;
  }
}
</style>
