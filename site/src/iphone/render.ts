import es from '../i18n/es.json'
import en from '../i18n/en.json'
import figuresRaw from '../data/iphone-guide.json'
import { icon } from '../lib/icons'
import { LATEST_URL, REPO } from '../lib/releases'

export type GuideLang = 'es' | 'en'

export const IOS_SOURCE_URL = 'https://luisrivera-end.github.io/openfy/source.json'
const TAILSCALE_GUIDE_URL = 'https://github.com/LuisRivera-end/openfy#iphone-fuera-de-casa-con-tailscale'

interface GuideFigure {
  file: string
  width: number
  height: number
  altKey: string
  captionKey?: string
}

interface OfficialLink {
  label: string
  url: string
}

interface GuideStep {
  id: string
  title: string
  badge?: string
  text: string
  officialLinks?: OfficialLink[]
}

interface GuideIssue {
  q: string
  a: string
}

interface GuideMethod {
  id: string
  name: string
  summary: string
  badges: string[]
  usesSource: boolean
  usesIpa: boolean
  requirements: string[]
  computerTitle: string
  computerSteps: GuideStep[]
  iphoneSteps: GuideStep[]
  refresh: string
  update: string
  issues: GuideIssue[]
  sources: OfficialLink[]
}

interface CompareRow {
  id: string
  name: string
  tagline: string
  computer: string
  vpn: string
  refresh: string
  updates: string
  jumpLabel: string
}

interface CommonItem {
  label: string
  text: string
}

type Tree = { [key: string]: unknown }

const dictionaries: Record<GuideLang, Tree> = { es, en }
const figures = figuresRaw as Record<string, GuideFigure>

const escapeHtml = (value: string) =>
  value.replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!)

function lookup(lang: GuideLang, key: string): unknown {
  let node: unknown = dictionaries[lang]
  for (const part of key.split('.')) node = node && typeof node === 'object' ? (node as Tree)[part] : undefined
  return node
}

function createTranslator(lang: GuideLang) {
  const tr = (key: string): string => {
    const value = lookup(lang, key)
    return typeof value === 'string' ? escapeHtml(value) : escapeHtml(key)
  }
  const list = <T>(key: string): T[] => {
    const value = lookup(lang, key)
    return Array.isArray(value) ? (value as T[]) : []
  }
  return { tr, list }
}

function renderSourceBox(tr: (k: string) => string, idSuffix: string): string {
  const labelId = `guide-source-label-${idSuffix}`
  return `<div class="guide-source-box">
    <span class="guide-source-label" id="${labelId}">${tr('download.iosSourceLabel')}</span>
    <div class="guide-source-row">
      <code class="guide-source-url" aria-labelledby="${labelId}">${IOS_SOURCE_URL}</code>
      <button type="button" class="guide-copy-btn" data-copy-source>
        ${icon('copy')}
        <span>${tr('download.iosCopy')}</span>
      </button>
    </div>
    <p class="guide-copy-status sr-only" role="status" aria-live="polite"></p>
  </div>`
}

function renderIpaBox(tr: (k: string) => string, compact: boolean): string {
  return `<div class="guide-ipa-box${compact ? ' is-compact' : ''}">
    <a class="btn btn-primary guide-ipa-btn" data-ipa-download href="${LATEST_URL}" rel="noopener">
      ${icon('download')}
      <span>${tr('download.iosCta')}</span>
    </a>
    <div class="download-card-meta guide-ipa-meta" data-ipa-meta aria-live="polite"></div>
  </div>`
}

function renderStep(
  step: GuideStep,
  index: number,
  tr: (k: string) => string,
  guideImgBase: string
): string {
  const fig = figures[step.id]
  const figureHtml = fig?.file
    ? `<figure class="guide-figure">
        <img src="${guideImgBase}${escapeHtml(fig.file)}" width="${fig.width}" height="${fig.height}" loading="lazy" decoding="async" alt="${tr(fig.altKey)}">
        ${fig.captionKey ? `<figcaption>${tr(fig.captionKey)}</figcaption>` : ''}
      </figure>`
    : ''

  const links = step.officialLinks ?? []
  const linksHtml = links.length
    ? `<div class="guide-step-links">
        ${links.map(link => `<a class="guide-ext-link" href="${escapeHtml(link.url)}" rel="noopener" target="_blank"><span>${escapeHtml(link.label)}</span>${icon('external')}</a>`).join('')}
      </div>`
    : ''

  const badgeHtml = step.badge
    ? `<span class="guide-step-os">${escapeHtml(step.badge)}</span>`
    : ''

  return `<li class="guide-step" data-step-id="${escapeHtml(step.id)}">
    <span class="guide-step-num" aria-hidden="true">${index + 1}</span>
    <div class="guide-step-body">
      <div class="guide-step-head">
        <h4 class="guide-step-title">${escapeHtml(step.title)}</h4>
        ${badgeHtml}
      </div>
      <p class="guide-step-text">${escapeHtml(step.text)}</p>
      ${figureHtml}
      ${linksHtml}
    </div>
  </li>`
}

function renderMethod(method: GuideMethod, tr: (k: string) => string, guideImgBase: string): string {
  const utilityHtml = method.usesSource
    ? renderSourceBox(tr, method.id)
    : method.usesIpa
      ? renderIpaBox(tr, true)
      : ''

  return `<article id="${escapeHtml(method.id)}" class="guide-method" aria-labelledby="${escapeHtml(method.id)}-title">
    <header class="guide-method-head">
      <div class="guide-method-top">
        <h2 class="title guide-method-title" id="${escapeHtml(method.id)}-title">${escapeHtml(method.name)}</h2>
        <ul class="guide-badges" aria-label="${escapeHtml(method.name)}">
          ${method.badges.map(badge => `<li class="guide-badge">${escapeHtml(badge)}</li>`).join('')}
        </ul>
      </div>
      <p class="guide-method-summary">${escapeHtml(method.summary)}</p>
      ${utilityHtml}
    </header>

    <section class="guide-subblock guide-reqs" aria-labelledby="${escapeHtml(method.id)}-reqs">
      <h3 class="guide-subtitle" id="${escapeHtml(method.id)}-reqs">${tr('iphoneGuide.labels.requirements')}</h3>
      <ul class="guide-req-list">
        ${method.requirements.map(req => `<li>${icon('check')}<span>${escapeHtml(req)}</span></li>`).join('')}
      </ul>
    </section>

    <section class="guide-subblock" aria-labelledby="${escapeHtml(method.id)}-computer">
      <h3 class="guide-subtitle" id="${escapeHtml(method.id)}-computer">${escapeHtml(method.computerTitle)}</h3>
      <ol class="guide-steps">
        ${method.computerSteps.map((step, i) => renderStep(step, i, tr, guideImgBase)).join('')}
      </ol>
    </section>

    <section class="guide-subblock" aria-labelledby="${escapeHtml(method.id)}-iphone">
      <h3 class="guide-subtitle" id="${escapeHtml(method.id)}-iphone">${tr('iphoneGuide.labels.onIphone')}</h3>
      <ol class="guide-steps">
        ${method.iphoneSteps.map((step, i) => renderStep(step, i, tr, guideImgBase)).join('')}
      </ol>
    </section>

    <div class="guide-maintenance">
      <section class="guide-maint-card" aria-labelledby="${escapeHtml(method.id)}-refresh">
        <h3 class="guide-maint-title" id="${escapeHtml(method.id)}-refresh">${icon('refresh')}<span>${tr('iphoneGuide.labels.refresh')}</span></h3>
        <p>${escapeHtml(method.refresh)}</p>
      </section>
      <section class="guide-maint-card" aria-labelledby="${escapeHtml(method.id)}-update">
        <h3 class="guide-maint-title" id="${escapeHtml(method.id)}-update">${icon('download')}<span>${tr('iphoneGuide.labels.update')}</span></h3>
        <p>${escapeHtml(method.update)}</p>
      </section>
    </div>

    <section class="guide-subblock" aria-labelledby="${escapeHtml(method.id)}-issues">
      <h3 class="guide-subtitle" id="${escapeHtml(method.id)}-issues">${tr('iphoneGuide.labels.troubleshooting')}</h3>
      <div class="guide-issues">
        ${method.issues.map((issue, idx) => `<details class="faq-item guide-issue" id="${escapeHtml(method.id)}-issue-${idx + 1}">
          <summary class="faq-summary guide-issue-summary">
            <span class="faq-question">${escapeHtml(issue.q)}</span>
            <span class="faq-chevron" aria-hidden="true">${icon('chevronDown')}</span>
          </summary>
          <div class="faq-answer">
            <p class="body faq-answer-text">${escapeHtml(issue.a)}</p>
          </div>
        </details>`).join('')}
      </div>
    </section>

    <section class="guide-subblock guide-sources" aria-labelledby="${escapeHtml(method.id)}-sources">
      <h3 class="guide-subtitle" id="${escapeHtml(method.id)}-sources">${tr('iphoneGuide.labels.sources')}</h3>
      <ul class="guide-source-list">
        ${method.sources.map(src => `<li><a class="guide-ext-link" href="${escapeHtml(src.url)}" rel="noopener" target="_blank"><span>${escapeHtml(src.label)}</span>${icon('external')}</a></li>`).join('')}
      </ul>
      <p class="guide-sources-date">${tr('iphoneGuide.labels.sourcesChecked')}</p>
    </section>
  </article>`
}

export function renderIphonePage(lang: GuideLang): string {
  const { tr, list } = createTranslator(lang)
  const homeHref = '../'
  const rootPrefix = lang === 'en' ? '../../' : '../'
  const guideImgBase = `${rootPrefix}guide/`
  const otherLangHref = lang === 'en' ? '../../iphone/' : '../en/iphone/'
  const otherLangCode = lang === 'en' ? 'es' : 'en'

  const commonItems = list<CommonItem>('iphoneGuide.common.items')
  const compareRows = list<CompareRow>('iphoneGuide.compare.rows')
  const methods = list<GuideMethod>('iphoneGuide.methods')

  return `<header class="nav is-glass guide-nav" id="nav">
    <div class="nav-inner">
      <a class="nav-brand" href="${homeHref}" aria-label="Openfy"><img src="${rootPrefix}openfy.svg" alt="" width="26" height="26"><span>Openfy</span></a>
      <nav class="nav-links" id="nav-links" aria-label="${tr('iphoneGuide.nav.tocLabel')}">
        <a href="${homeHref}">${tr('iphoneGuide.nav.home')}</a>
        <a href="#comparar">${tr('iphoneGuide.nav.compare')}</a>
        <a href="#altstore">${tr('iphoneGuide.nav.altstore')}</a>
        <a href="#sidestore">${tr('iphoneGuide.nav.sidestore')}</a>
        <a href="#sideloadly">${tr('iphoneGuide.nav.sideloadly')}</a>
      </nav>
      <div class="nav-actions">
        <a class="nav-lang" href="${otherLangHref}" hreflang="${otherLangCode}">${tr('nav.langLabel')}</a>
        <a class="nav-cta" data-ipa-download href="${LATEST_URL}" rel="noopener" aria-label="${tr('download.iosCta')}">${icon('download')}<span>.ipa</span></a>
        <button class="nav-menu" type="button" aria-expanded="false" aria-controls="nav-links" aria-label="${tr('nav.menu')}"><i></i><i></i></button>
      </div>
    </div>
  </header>

  <main id="main" tabindex="-1" class="guide-main">
    <section class="guide-hero" id="top" aria-labelledby="guide-title">
      <div class="wrap">
        <a class="guide-back" href="${homeHref}">${icon('arrowLeft')}<span>${tr('iphoneGuide.nav.back')}</span></a>
        <p class="kicker">${tr('iphoneGuide.hero.eyebrow')}</p>
        <h1 class="headline guide-title" id="guide-title">${tr('iphoneGuide.hero.title')}</h1>
        <p class="lead guide-lead">${tr('iphoneGuide.hero.lead')}</p>

        <p class="guide-privacy-note">${icon('shield')}<span>${tr('iphoneGuide.hero.privacyNote')}</span></p>

        <div class="guide-utilities">
          <div class="guide-util-card">
            <h2 class="guide-util-title">${tr('iphoneGuide.hero.downloadTitle')}</h2>
            ${renderIpaBox(tr, false)}
            <a class="btn-link guide-tailscale-alt" href="${TAILSCALE_GUIDE_URL}" rel="noopener" target="_blank">
              <span>${tr('download.iosTailscaleAlt')}</span>
            </a>
          </div>
          <div class="guide-util-card">
            <h2 class="guide-util-title">${tr('iphoneGuide.hero.sourceTitle')}</h2>
            ${renderSourceBox(tr, 'hero')}
            <p class="guide-days-note">${tr('download.iosSevenDays')}</p>
          </div>
        </div>

        <nav class="guide-quick-jumps" aria-label="${tr('iphoneGuide.nav.tocLabel')}">
          <a href="#comparar">${tr('iphoneGuide.nav.compare')}</a>
          <a href="#altstore">${tr('iphoneGuide.nav.altstore')}</a>
          <a href="#sidestore">${tr('iphoneGuide.nav.sidestore')}</a>
          <a href="#sideloadly">${tr('iphoneGuide.nav.sideloadly')}</a>
        </nav>

        <div class="guide-common" aria-labelledby="guide-common-title">
          <h2 class="guide-common-title" id="guide-common-title">${tr('iphoneGuide.common.title')}</h2>
          <dl class="guide-common-grid">
            ${commonItems.map(item => `<div class="guide-common-item">
              <dt>${escapeHtml(item.label)}</dt>
              <dd>${escapeHtml(item.text)}</dd>
            </div>`).join('')}
          </dl>
        </div>
      </div>
    </section>

    <section class="guide-compare" id="comparar" aria-labelledby="compare-title">
      <div class="wrap">
        <div class="guide-section-head">
          <h2 class="title" id="compare-title">${tr('iphoneGuide.compare.title')}</h2>
          <p class="body guide-section-lead">${tr('iphoneGuide.compare.lead')}</p>
        </div>

        <div class="guide-table-wrap">
          <table class="guide-compare-table" role="table">
            <thead role="rowgroup">
              <tr role="row">
                <th scope="col" role="columnheader">${tr('iphoneGuide.compare.columns.method')}</th>
                <th scope="col" role="columnheader">${tr('iphoneGuide.compare.columns.computer')}</th>
                <th scope="col" role="columnheader">${tr('iphoneGuide.compare.columns.vpn')}</th>
                <th scope="col" role="columnheader">${tr('iphoneGuide.compare.columns.refresh')}</th>
                <th scope="col" role="columnheader">${tr('iphoneGuide.compare.columns.updates')}</th>
                <th scope="col" role="columnheader">${tr('iphoneGuide.compare.columns.action')}</th>
              </tr>
            </thead>
            <tbody role="rowgroup">
              ${compareRows.map(row => `<tr role="row">
                <th scope="row" role="rowheader" class="guide-col-method">
                  <span class="guide-row-name">${escapeHtml(row.name)}</span>
                  <span class="guide-row-tagline">${escapeHtml(row.tagline)}</span>
                </th>
                <td role="cell" data-label="${tr('iphoneGuide.compare.columns.computer')}">${escapeHtml(row.computer)}</td>
                <td role="cell" data-label="${tr('iphoneGuide.compare.columns.vpn')}">${escapeHtml(row.vpn)}</td>
                <td role="cell" data-label="${tr('iphoneGuide.compare.columns.refresh')}">${escapeHtml(row.refresh)}</td>
                <td role="cell" data-label="${tr('iphoneGuide.compare.columns.updates')}">${escapeHtml(row.updates)}</td>
                <td role="cell" class="guide-col-action">
                  <a class="guide-jump-btn" href="#${escapeHtml(row.id)}"><span>${escapeHtml(row.jumpLabel)}</span>${icon('arrowRight')}</a>
                </td>
              </tr>`).join('')}
            </tbody>
          </table>
        </div>

        <aside class="guide-callout" aria-labelledby="windows-conflict-title">
          <h3 class="guide-callout-title" id="windows-conflict-title">${tr('iphoneGuide.compare.windowsConflictTitle')}</h3>
          <p>${tr('iphoneGuide.compare.windowsConflictBody')}</p>
        </aside>
      </div>
    </section>

    <div class="guide-body-wrap wrap">
      <aside class="guide-toc" aria-label="${tr('iphoneGuide.nav.tocLabel')}">
        <p class="guide-toc-title">${tr('iphoneGuide.nav.tocLabel')}</p>
        <nav aria-label="${tr('iphoneGuide.nav.tocLabel')}">
          <a href="#comparar">${tr('iphoneGuide.nav.compare')}</a>
          <a href="#altstore">${tr('iphoneGuide.nav.altstore')}</a>
          <a href="#sidestore">${tr('iphoneGuide.nav.sidestore')}</a>
          <a href="#sideloadly">${tr('iphoneGuide.nav.sideloadly')}</a>
        </nav>
        <div class="guide-toc-foot">
          <a href="${homeHref}#download">${tr('iphoneGuide.nav.back')}</a>
          <a href="${otherLangHref}" hreflang="${otherLangCode}">${tr('nav.langLabel')}</a>
        </div>
      </aside>

      <div class="guide-articles">
        ${methods.map(method => renderMethod(method, tr, guideImgBase)).join('')}
      </div>
    </div>
  </main>

  <footer class="footer" id="footer">
    <div class="wrap footer-inner">
      <div class="footer-brand"><img src="${rootPrefix}openfy.svg" alt="" width="40" height="40"><div><b>Openfy</b><p>${tr('footer.tagline')}</p></div></div>
      <nav class="footer-links" aria-label="Openfy">
        <a href="${homeHref}">${tr('iphoneGuide.nav.back')}</a>
        <a href="https://github.com/${REPO}" rel="noopener">${icon('github')}${tr('footer.github')}</a>
        <a href="https://github.com/${REPO}/blob/main/LICENSE" rel="noopener">${tr('footer.license')}</a>
        <a href="${otherLangHref}" hreflang="${otherLangCode}">${tr('nav.langLabel')}</a>
      </nav>
      <p class="footer-note">${tr('footer.disclaimer')}</p>
      <p class="footer-note">© ${new Date().getFullYear()} Openfy · ${tr('footer.madeWith')}</p>
    </div>
  </footer>`
}
