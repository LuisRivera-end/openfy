import type { SectionModule } from '../types'
import { otherLangHref } from '../lib/i18n'
import { icon } from '../lib/icons'
import { CONDITIONS, ScrollTrigger } from '../lib/motion'
import logo from '../assets/openfy.svg'
import './nav.css'

export const nav: SectionModule = {
  render: t => `<header class="nav" id="nav">
    <div class="nav-inner">
      <a class="nav-brand" href="#top" aria-label="Openfy"><img src="${logo}" alt="" width="26" height="26"><span>Openfy</span></a>
      <nav class="nav-links" id="nav-links" aria-label="${t('nav.features')}">
        <a href="#features">${t('nav.features')}</a>
        <a href="#how">${t('nav.how')}</a>
        <a href="#car">${t('nav.car')}</a>
        <a href="#download">${t('nav.download')}</a>
        <a href="#faq">${t('nav.faq')}</a>
        <a href="#news">${t('nav.news')}</a>
      </nav>
      <div class="nav-actions">
        <a class="nav-lang" href="${otherLangHref}" hreflang="${t('nav.langLabel') === 'English' ? 'en' : 'es'}">${t('nav.langLabel')}</a>
        <a class="nav-cta" href="#download" aria-label="${t('nav.cta')}">${icon('download')}<span>${t('nav.cta')}</span></a>
        <button class="nav-menu" type="button" aria-expanded="false" aria-controls="nav-links" aria-label="${t('nav.menu')}"><i></i><i></i></button>
      </div>
    </div>
  </header>`,
  animate(root, { mm }) {
    // Phones and small tablets: the same links open as a panel under the bar.
    const menu = root.querySelector<HTMLButtonElement>('.nav-menu')!
    const toggle = (open: boolean) => { root.classList.toggle('is-open', open); menu.setAttribute('aria-expanded', String(open)) }
    menu.addEventListener('click', () => toggle(!root.classList.contains('is-open')))
    root.querySelector('.nav-inner')!.addEventListener('click', event => { if ((event.target as Element).closest('a')) toggle(false) })
    // On the document: Safari does not focus a clicked button.
    document.addEventListener('keydown', event => { if (event.key === 'Escape' && root.classList.contains('is-open')) { toggle(false); menu.focus() } })
    document.addEventListener('pointerdown', event => { if (!root.contains(event.target as Node)) toggle(false) })

    // Glass appears once the hero starts to leave; the nav hides while scrolling down and returns on scroll up.
    mm.add(CONDITIONS, () => {
      const glass = ScrollTrigger.create({ start: 40, end: 'max', toggleClass: { targets: root, className: 'is-glass' } })
      const hide = ScrollTrigger.create({
        start: () => window.innerHeight,
        end: 'max',
        onUpdate: self => root.classList.toggle('is-hidden', self.direction === 1 && !root.classList.contains('is-open') && !root.contains(document.activeElement)),
        onLeaveBack: () => root.classList.remove('is-hidden')
      })
      return () => { glass.kill(); hide.kill(); root.classList.remove('is-glass', 'is-hidden') }
    })
  }
}
