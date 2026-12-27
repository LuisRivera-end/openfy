import './styles/base.css'
import './sections/nav.css'
import './sections/footer.css'
import './sections/faq.css'
import './iphone/iphone.css'

import { t, locale, escapeHtml } from './lib/i18n'
import { icon } from './lib/icons'
import { loadRelease, formatDate, formatSize, RELEASES_URL, type ReleaseInfo } from './lib/releases'
import { IOS_SOURCE_URL } from './iphone/render'

async function copyText(text: string): Promise<boolean> {
  if (typeof navigator !== 'undefined' && navigator.clipboard?.writeText) {
    try {
      await navigator.clipboard.writeText(text)
      return true
    } catch {
      // Fall through to legacy copy command when clipboard permission or context fails.
    }
  }
  try {
    const area = document.createElement('textarea')
    area.value = text
    area.setAttribute('readonly', '')
    area.style.position = 'fixed'
    area.style.opacity = '0'
    area.style.pointerEvents = 'none'
    document.body.appendChild(area)
    area.select()
    const ok = document.execCommand('copy')
    area.remove()
    return ok
  } catch {
    return false
  }
}

// Mobile nav menu toggle (progressive enhancement)
const nav = document.getElementById('nav')
const menuBtn = nav?.querySelector<HTMLButtonElement>('.nav-menu')
if (nav && menuBtn) {
  const toggle = (open: boolean) => {
    nav.classList.toggle('is-open', open)
    menuBtn.setAttribute('aria-expanded', String(open))
  }
  menuBtn.addEventListener('click', () => toggle(!nav.classList.contains('is-open')))
  nav.querySelector('.nav-inner')?.addEventListener('click', event => {
    if ((event.target as Element).closest('a')) toggle(false)
  })
  document.addEventListener('keydown', event => {
    if (event.key === 'Escape' && nav.classList.contains('is-open')) {
      toggle(false)
      menuBtn.focus()
    }
  })
  document.addEventListener('pointerdown', event => {
    if (!nav.contains(event.target as Node)) toggle(false)
  })
}

// Copy Source URL controls
const copyButtons = document.querySelectorAll<HTMLButtonElement>('[data-copy-source]')
for (const copyBtn of copyButtons) {
  const box = copyBtn.closest<HTMLElement>('.guide-source-box')
  const sourceEl = box?.querySelector<HTMLElement>('.guide-source-url')
  const statusEl = box?.querySelector<HTMLElement>('.guide-copy-status')
  if (!statusEl) continue

  let resetTimer = 0
  const defaultMarkup = `${icon('copy')}<span>${t('download.iosCopy')}</span>`
  const copiedMarkup = `${icon('check')}<span>${t('download.iosCopied')}</span>`

  copyBtn.addEventListener('click', async () => {
    window.clearTimeout(resetTimer)
    const ok = await copyText(IOS_SOURCE_URL)
    if (ok) {
      copyBtn.classList.add('is-copied')
      copyBtn.innerHTML = copiedMarkup
      statusEl.className = 'guide-copy-status sr-only'
      statusEl.textContent = ''
      requestAnimationFrame(() => {
        statusEl.textContent = t('download.iosCopiedStatus')
      })
      resetTimer = window.setTimeout(() => {
        copyBtn.classList.remove('is-copied')
        copyBtn.innerHTML = defaultMarkup
      }, 2500)
    } else {
      copyBtn.classList.remove('is-copied')
      copyBtn.innerHTML = defaultMarkup
      statusEl.className = 'guide-copy-status is-error'
      statusEl.textContent = t('download.iosCopyError')
      if (sourceEl && typeof window.getSelection === 'function') {
        const selection = window.getSelection()
        const range = document.createRange()
        range.selectNodeContents(sourceEl)
        selection?.removeAllRanges()
        selection?.addRange(range)
      }
    }
  })
}

// Resolve latest GitHub release for all .ipa download buttons and metadata blocks
const ipaButtons = [...document.querySelectorAll<HTMLAnchorElement>('[data-ipa-download]')]
const ipaMetas = [...document.querySelectorAll<HTMLElement>('[data-ipa-meta]')]

const applyRelease = (release: ReleaseInfo | null) => {
  const unavailable = `<p class="download-unavailable">${t('download.unavailable')}</p>`
  if (!release) {
    for (const meta of ipaMetas) meta.innerHTML = unavailable
    return
  }
  const asset = release.ios
  if (!asset) {
    for (const btn of ipaButtons) {
      btn.href = RELEASES_URL
      if (btn.classList.contains('guide-ipa-btn')) {
        const span = btn.querySelector('span')
        if (span) span.innerHTML = t('download.allReleases')
      }
    }
    for (const meta of ipaMetas) {
      meta.innerHTML = `<p class="download-unavailable">${t('download.missing')}</p>`
    }
    return
  }

  for (const btn of ipaButtons) btn.href = asset.url
  const checksums = release.checksums
    ? `<a class="download-checksums" href="${escapeHtml(release.checksums.url)}" rel="noopener" target="_blank">${t('download.checksums')}</a>`
    : ''
  const metaHtml = `
    <div class="download-meta-row">
      <span class="download-version">${t('download.latest', { version: release.version })}</span>
      <span class="download-dot" aria-hidden="true">·</span><span class="download-size">${escapeHtml(formatSize(asset.size, locale))}</span>
    </div>
    <div class="download-date">${t('download.published', { date: formatDate(release.date, locale) })}</div>
    ${checksums}`
  for (const meta of ipaMetas) meta.innerHTML = metaHtml
}

loadRelease().then(applyRelease, () => applyRelease(null))

// Accessible in-page anchor focus management
const prefersReduced = () => window.matchMedia('(prefers-reduced-motion: reduce)').matches

document.addEventListener('click', event => {
  const link = (event.target as Element).closest<HTMLAnchorElement>('a[href^="#"]')
  if (!link || link.hash.length < 2) return
  const target = document.getElementById(link.hash.slice(1))
  if (!target) return
  event.preventDefault()
  target.scrollIntoView({ behavior: prefersReduced() ? 'auto' : 'smooth', block: 'start' })
  if (!target.matches('a, button, input, [tabindex]')) target.setAttribute('tabindex', '-1')
  target.focus({ preventScroll: true })
  history.replaceState(null, '', link.hash)
})

// Highlight active section in desktop sticky TOC
const tocLinks = [...document.querySelectorAll<HTMLAnchorElement>('.guide-toc nav a[href^="#"]')]
if (tocLinks.length > 0 && 'IntersectionObserver' in window) {
  const sections = tocLinks
    .map(link => document.getElementById(link.hash.slice(1)))
    .filter((el): el is HTMLElement => Boolean(el))

  const setActive = (id: string) => {
    for (const link of tocLinks) {
      if (link.hash === `#${id}`) link.setAttribute('aria-current', 'location')
      else link.removeAttribute('aria-current')
    }
  }

  const observer = new IntersectionObserver(
    entries => {
      const visible = entries.find(e => e.isIntersecting)
      if (visible) setActive(visible.target.id)
    },
    { rootMargin: '-20% 0px -65% 0px' }
  )
  for (const section of sections) observer.observe(section)
}
