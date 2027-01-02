import type { SectionModule } from '../types'
import { t, locale, escapeHtml } from '../lib/i18n'
import { icon } from '../lib/icons'
import { CONDITIONS, EASE, gsap, ScrollTrigger } from '../lib/motion'
import { loadRelease, loadMacBeta, formatDate, formatSize, LATEST_URL, RELEASES_URL, type ReleaseInfo } from '../lib/releases'
import './download.css'

export type Platform = 'windows' | 'linux' | 'android' | 'ios' | 'macos' | null

export const IOS_SOURCE_URL = 'https://luisrivera-end.github.io/openfy/source.json'
const TAILSCALE_GUIDE_URL = 'https://github.com/LuisRivera-end/openfy#iphone-fuera-de-casa-con-tailscale'

interface IosMethodLink {
  label: string
  url: string
}

interface IosMethod {
  id: string
  name: string
  bestFor: string
  steps: string[]
  tutorialLabel: string
  links: IosMethodLink[]
}

/**
 * Detects visitor platform to provide a highlighted state on the corresponding card.
 * /Android/ -> android; iPhone/iPad/iPod or macOS with touch -> ios; /Windows/ -> windows; /Linux/ -> linux; other Macintosh -> macos.
 */
export function detectPlatform(): Platform {
  if (typeof navigator === 'undefined') return null
  const ua = navigator.userAgent
  if (/Android/i.test(ua)) return 'android'
  if (/iPhone|iPad|iPod/i.test(ua) || (/Macintosh/i.test(ua) && (navigator.maxTouchPoints ?? 0) > 1)) return 'ios'
  if (/Windows/i.test(ua)) return 'windows'
  if (/Linux/i.test(ua)) return 'linux'
  if (/Macintosh/i.test(ua)) return 'macos'
  return null
}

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

export const download: SectionModule = {
  render(t) {
    const platform = detectPlatform()
    const iosMethods = t.list<IosMethod>('download.iosMethods')

    // The detected platform comes first in the DOM, so reading, focus and visual order agree.
    const cards = {
      windows: `          <!-- Windows Card -->
          <div class="download-card download-card-standard download-card-windows${platform === 'windows' ? ' is-highlighted' : ''}">
            <div class="download-card-header">
              <div class="download-card-icon" aria-hidden="true">${icon('windows')}</div>
              <h3 class="download-card-title">${t('download.windowsName')}</h3>
              <p class="download-card-req">${t('download.windowsReq')}</p>
            </div>
            <p class="download-card-note">${t('download.windowsNote')}</p>
            <div class="download-card-action">
              <a class="btn btn-primary download-btn download-btn-windows" href="${LATEST_URL}" rel="noopener">
                ${icon('download')}
                <span>${t('download.windowsCta')}</span>
              </a>
              <div class="download-card-meta download-card-meta-windows" aria-live="polite"></div>
            </div>
          </div>

`,
      linux: `          <!-- Linux Card -->
          <div class="download-card download-card-standard download-card-linux${platform === 'linux' ? ' is-highlighted' : ''}">
            <div class="download-card-header">
              <div class="download-card-icon" aria-hidden="true">${icon('linux')}</div>
              <h3 class="download-card-title">${t('download.linuxName')}</h3>
              <p class="download-card-req">${t('download.linuxReq')}</p>
            </div>
            <p class="download-card-note">${t('download.linuxNote')}</p>
            <div class="download-card-action">
              <a class="btn btn-primary download-btn download-btn-linux" href="${LATEST_URL}" rel="noopener">
                ${icon('download')}
                <span>${t('download.linuxCta')}</span>
              </a>
              <div class="download-card-meta download-card-meta-linux" aria-live="polite"></div>
            </div>
          </div>

`,
      android: `          <!-- Android Card -->
          <div class="download-card download-card-standard download-card-android${platform === 'android' ? ' is-highlighted' : ''}">
            <div class="download-card-header">
              <div class="download-card-icon" aria-hidden="true">${icon('android')}</div>
              <h3 class="download-card-title">${t('download.androidName')}</h3>
              <p class="download-card-req">${t('download.androidReq')}</p>
            </div>
            <p class="download-card-note">${t('download.androidNote')}</p>
            <div class="download-card-action">
              <a class="btn btn-primary download-btn download-btn-android" href="${LATEST_URL}" rel="noopener">
                ${icon('download')}
                <span>${t('download.androidCta')}</span>
              </a>
              <div class="download-card-meta download-card-meta-android" aria-live="polite"></div>
            </div>
          </div>

`,
      ios: `          <!-- iPhone Card -->
          <div class="download-card download-card-ios${platform === 'ios' ? ' is-highlighted' : ''}">
            <div class="download-ios-summary">
              <div class="download-card-header">
                <div class="download-card-icon" aria-hidden="true">${icon('phone')}</div>
                <h3 class="download-card-title">${t('download.iosName')}</h3>
                <p class="download-card-req">${t('download.iosReq')}</p>
              </div>
              <p class="download-card-note">${t('download.iosNote')}</p>
              <div class="download-card-action">
                <a class="btn btn-primary download-btn download-btn-ios" href="${LATEST_URL}" rel="noopener">
                  ${icon('download')}
                  <span>${t('download.iosCta')}</span>
                </a>
                <div class="download-card-meta download-card-meta-ios" aria-live="polite"></div>
              </div>
              <a class="btn-link download-ios-alt" href="${TAILSCALE_GUIDE_URL}" rel="noopener" target="_blank">
                <span>${t('download.iosTailscaleAlt')}</span>
              </a>
            </div>

            <div class="download-ios-guide">
              <p class="download-ios-guide-title">${t('download.iosGuideTitle')}</p>
              <div class="download-ios-tabs" role="tablist" aria-label="${t('download.iosTabsLabel')}">
                ${iosMethods.map((method, index) => `<button type="button" class="download-ios-tab" role="tab" id="ios-tab-${method.id}" aria-controls="ios-panel-${method.id}" aria-selected="${index === 0 ? 'true' : 'false'}" tabindex="${index === 0 ? '0' : '-1'}" data-ios-method="${method.id}">${method.name}</button>`).join('')}
              </div>

              <div class="download-ios-panels">
                ${iosMethods.map(method => `<div class="download-ios-panel" role="tabpanel" id="ios-panel-${method.id}" aria-labelledby="ios-tab-${method.id}" data-ios-panel="${method.id}">
                  <h4 class="download-ios-panel-heading">${method.name}</h4>
                  <p class="download-ios-best">${method.bestFor}</p>
                  <ol class="download-steps">
                    ${method.steps.map((step, stepIndex) => `<li class="download-step"><span class="download-step-num" aria-hidden="true">${stepIndex + 1}</span><span class="download-step-text">${step}</span></li>`).join('')}
                  </ol>
                  <div class="download-ios-links">
                    <a class="download-ios-link download-ios-tutorial" href="./iphone/#${method.id}"><span>${method.tutorialLabel}</span>${icon('arrowRight')}</a>
                    ${method.links.map(link => `<a class="download-ios-link" href="${link.url}" rel="noopener" target="_blank"><span>${link.label}</span>${icon('external')}</a>`).join('')}
                  </div>
                </div>`).join('')}
              </div>

              <div class="download-ios-source">
                <span class="download-ios-source-label" id="ios-source-label">${t('download.iosSourceLabel')}</span>
                <div class="download-ios-source-row">
                  <code class="download-ios-source-url" aria-labelledby="ios-source-label">${IOS_SOURCE_URL}</code>
                  <button type="button" class="download-ios-copy" data-copy-source>
                    ${icon('copy')}
                    <span>${t('download.iosCopy')}</span>
                  </button>
                </div>
                <p class="download-ios-copy-status sr-only" role="status" aria-live="polite"></p>
              </div>

              <p class="download-ios-days">${t('download.iosSevenDays')}</p>
            </div>
          </div>
`,
      // Hidden until GitHub has a beta with a disk image: the card never offers a missing download.
      macos: `          <!-- Mac Card -->
          <div class="download-card download-card-ios download-card-macos${platform === 'macos' ? ' is-highlighted' : ''}" hidden>
            <div class="download-ios-summary">
              <div class="download-card-header">
                <div class="download-card-icon" aria-hidden="true">${icon('laptop')}</div>
                <h3 class="download-card-title">${t('download.macosName')}</h3>
                <p class="download-card-req">${t('download.macosReq')}</p>
              </div>
              <p class="download-card-note">${t('download.macosNote')}</p>
              <div class="download-card-action">
                <a class="btn btn-primary download-btn download-btn-macos" href="${RELEASES_URL}" rel="noopener">
                  ${icon('download')}
                  <span>${t('download.macosCta')}</span>
                </a>
                <div class="download-card-meta download-card-meta-macos" aria-live="polite"></div>
              </div>
            </div>
            <div class="download-ios-guide download-macos-guide">
              <p class="download-ios-guide-title">${t('download.macosGuideTitle')}</p>
              <ol class="download-steps">
                ${t.list<string>('download.macosSteps').map((step, index) => `<li class="download-step"><span class="download-step-num" aria-hidden="true">${index + 1}</span><span class="download-step-text">${step}</span></li>`).join('')}
              </ol>
              <p class="download-ios-days">${t('download.macosGatekeeper')}</p>
            </div>
          </div>
`
    }

    return `<section id="download" class="download block" aria-labelledby="download-title">
      <div class="wrap">
        <div class="download-head center">
          <p class="kicker">${t('download.kicker')}</p>
          <h2 class="headline" id="download-title">${t('download.title')}</h2>
          <p class="lead download-lead center">${t('download.body')}</p>
        </div>

        <div class="download-grid">
${(['windows', 'linux', 'android', 'macos', 'ios'] as const).slice().sort((x, y) => Number(y === platform) - Number(x === platform)).map(id => cards[id]).join('')}
        </div>

        <div class="download-footer center">
          <a class="btn-link download-all" href="${RELEASES_URL}" rel="noopener" target="_blank">
            <span>${t('download.allReleases')}</span>
            ${icon('arrowRight')}
          </a>
        </div>
      </div>
    </section>`
  },

  animate(root, { mm }) {
    // Interactive iOS method tabs & Source copy run outside mm.add so they work with reduced motion too.
    const guide = root.querySelector<HTMLElement>('.download-ios-guide:not(.download-macos-guide)')
    if (guide) {
      const tabs = [...guide.querySelectorAll<HTMLButtonElement>('[role="tab"]')]
      const panels = [...guide.querySelectorAll<HTMLElement>('[role="tabpanel"]')]
      if (tabs.length > 0 && panels.length === tabs.length) {
        guide.dataset.tabsReady = 'true'
        let activeIndex = 0

        const activate = (nextIndex: number, moveFocus: boolean) => {
          activeIndex = (nextIndex + tabs.length) % tabs.length
          tabs.forEach((tab, index) => {
            const selected = index === activeIndex
            tab.setAttribute('aria-selected', selected ? 'true' : 'false')
            tab.tabIndex = selected ? 0 : -1
          })
          panels.forEach((panel, index) => {
            panel.hidden = index !== activeIndex
          })
          if (moveFocus) tabs[activeIndex]?.focus()
          ScrollTrigger.refresh()
        }

        activate(0, false)

        tabs.forEach((tab, index) => {
          tab.addEventListener('click', () => activate(index, false))
          tab.addEventListener('keydown', event => {
            if (event.key === 'ArrowRight' || event.key === 'ArrowDown') {
              event.preventDefault()
              activate(activeIndex + 1, true)
            } else if (event.key === 'ArrowLeft' || event.key === 'ArrowUp') {
              event.preventDefault()
              activate(activeIndex - 1, true)
            } else if (event.key === 'Home') {
              event.preventDefault()
              activate(0, true)
            } else if (event.key === 'End') {
              event.preventDefault()
              activate(tabs.length - 1, true)
            }
          })
        })
      }

      const copyBtn = guide.querySelector<HTMLButtonElement>('[data-copy-source]')
      const sourceEl = guide.querySelector<HTMLElement>('.download-ios-source-url')
      const statusEl = guide.querySelector<HTMLElement>('.download-ios-copy-status')
      if (copyBtn && statusEl) {
        let resetTimer = 0
        const defaultMarkup = `${icon('copy')}<span>${t('download.iosCopy')}</span>`
        const copiedMarkup = `${icon('check')}<span>${t('download.iosCopied')}</span>`

        copyBtn.addEventListener('click', async () => {
          window.clearTimeout(resetTimer)
          const ok = await copyText(IOS_SOURCE_URL)
          if (ok) {
            copyBtn.classList.add('is-copied')
            copyBtn.innerHTML = copiedMarkup
            statusEl.className = 'download-ios-copy-status sr-only'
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
            statusEl.className = 'download-ios-copy-status is-error'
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
    }

    // Asynchronously resolve latest release data outside mm.add so it runs with reduced motion too.
    const unavailable = `<p class="download-unavailable">${t('download.unavailable')}</p>`
    const apply = (release: ReleaseInfo | null) => {
      if (!root.isConnected) return
      for (const id of ['windows', 'linux', 'android', 'ios'] as const) {
        const button = root.querySelector<HTMLAnchorElement>(`.download-btn-${id}`)
        const meta = root.querySelector<HTMLElement>(`.download-card-meta-${id}`)
        if (!button || !meta) continue
        if (!release) { meta.innerHTML = unavailable; continue }
        const asset = release[id]
        if (!asset) {
          // e.g. an Android-only release: never send someone to a page without their installer.
          button.href = RELEASES_URL
          button.querySelector('span')!.innerHTML = t('download.allReleases')
          meta.innerHTML = `<p class="download-unavailable">${t('download.missing')}</p>`
          continue
        }
        button.href = asset.url
        const checksums = release.checksums
          ? `<a class="download-checksums" href="${escapeHtml(release.checksums.url)}" rel="noopener" target="_blank">${t('download.checksums')}</a>`
          : ''
        meta.innerHTML = `
          <div class="download-meta-row">
            <span class="download-version">${t('download.latest', { version: release.version })}</span>
            <span class="download-dot" aria-hidden="true">·</span><span class="download-size">${escapeHtml(formatSize(asset.size, locale))}</span>
          </div>
          <div class="download-date">${t('download.published', { date: formatDate(release.date, locale) })}</div>
          ${id === 'linux' && release.linuxArm64 ? `<a class="download-checksums download-arm64" href="${escapeHtml(release.linuxArm64.url)}" rel="noopener">${t('download.linuxArm64', { size: escapeHtml(formatSize(release.linuxArm64.size, locale)) })}</a>` : ''}
          ${checksums}`
      }
      ScrollTrigger.refresh()
    }
    // Runs outside mm.add so it also happens with reduced motion; never blocks rendering.
    loadRelease().then(apply, () => apply(null))
    void loadMacBeta().then(beta => {
      const card = root.querySelector<HTMLElement>('.download-card-macos')
      if (!beta?.macos || !card || !root.isConnected) return
      card.querySelector<HTMLAnchorElement>('.download-btn-macos')!.href = beta.macos.url
      card.querySelector<HTMLElement>('.download-card-meta-macos')!.innerHTML = `
        <div class="download-meta-row">
          <span class="download-version">${t('download.macosBeta', { version: beta.version })}</span>
          <span class="download-dot" aria-hidden="true">·</span><span class="download-size">${escapeHtml(formatSize(beta.macos.size, locale))}</span>
        </div>
        <div class="download-date">${t('download.published', { date: formatDate(beta.date, locale) })}</div>
        ${beta.checksums ? `<a class="download-checksums" href="${escapeHtml(beta.checksums.url)}" rel="noopener" target="_blank">${t('download.checksums')}</a>` : ''}`
      card.hidden = false
      ScrollTrigger.refresh()
    })

    // Orchestrated motion with GSAP matchMedia
    mm.add(CONDITIONS, context => {
      const { motion, desktop } = context.conditions as Record<keyof typeof CONDITIONS, boolean>
      if (!motion) return

      const head = root.querySelector<HTMLElement>('.download-head')
      const cards = gsap.utils.toArray<HTMLElement>('.download-card', root)
      const footer = root.querySelector<HTMLElement>('.download-footer')

      // Scroll-triggered entrance choreography
      const tl = gsap.timeline({
        scrollTrigger: {
          trigger: root,
          start: 'top 72%',
          once: true
        }
      })

      if (head) {
        tl.from(head, {
          y: desktop ? 36 : 20,
          autoAlpha: 0,
          duration: 0.8,
          ease: EASE.out
        })
      }

      tl.from(
        cards,
        {
          y: desktop ? 50 : 24,
          scale: desktop ? 0.96 : 0.98,
          autoAlpha: 0,
          duration: 0.9,
          stagger: 0.12,
          ease: EASE.out,
          clearProps: 'transform,opacity'
        },
        desktop && head ? '-=0.5' : 0
      )

      if (footer) {
        tl.from(
          footer,
          {
            y: 16,
            autoAlpha: 0,
            duration: 0.6,
            ease: EASE.out,
            clearProps: 'transform,opacity'
          },
          '-=0.4'
        )
      }

      // Desktop interactive hover: pointer tracking for soft radial highlight
      const cleanups: (() => void)[] = []
      if (desktop && window.matchMedia('(hover: hover)').matches) {
        cards.forEach(card => {
          let rect: DOMRect | null = null

          const onEnter = (e: PointerEvent) => {
            rect = card.getBoundingClientRect()
            card.style.setProperty('--mx', `${e.clientX - rect.left}px`)
            card.style.setProperty('--my', `${e.clientY - rect.top}px`)
            card.addEventListener('pointermove', onMove)
          }

          const onMove = (e: PointerEvent) => {
            if (!rect) rect = card.getBoundingClientRect()
            card.style.setProperty('--mx', `${e.clientX - rect.left}px`)
            card.style.setProperty('--my', `${e.clientY - rect.top}px`)
          }

          const onLeave = () => {
            card.removeEventListener('pointermove', onMove)
            rect = null
          }

          card.addEventListener('pointerenter', onEnter)
          card.addEventListener('pointerleave', onLeave)

          cleanups.push(() => {
            card.removeEventListener('pointerenter', onEnter)
            card.removeEventListener('pointerleave', onLeave)
            card.removeEventListener('pointermove', onMove)
          })
        })
      }

      return () => {
        tl.kill()
        cleanups.forEach(fn => fn())
      }
    })
  }
}
