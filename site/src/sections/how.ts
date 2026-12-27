import type { SectionModule } from '../types'
import { icon, type IconName } from '../lib/icons'
import { CONDITIONS, EASE, gsap, ScrollTrigger } from '../lib/motion'
import './how.css'

const TAILSCALE_GUIDE_URL = 'https://github.com/LuisRivera-end/openfy#iphone-fuera-de-casa-con-tailscale'

interface ArchNode {
  id: string
  icon: IconName
  title: string
  body: string
  isPc: boolean
}

export const how: SectionModule = {
  render(t) {
    const nodes: ArchNode[] = [
      { id: 'iphone', icon: 'phone', title: t('how.iphone'), body: t('how.iphoneCaption'), isPc: false },
      { id: 'pc', icon: 'laptop', title: t('how.pc'), body: t('how.pcCaption'), isPc: true },
      { id: 'android', icon: 'android', title: t('how.android'), body: t('how.androidCaption'), isPc: false }
    ]
    const syncLabel = t('how.syncLabel')

    return `<section id="how" class="how block" aria-labelledby="how-title">
      <div class="wrap">
        <div class="how-header center">
          <p class="kicker">${t('how.kicker')}</p>
          <h2 class="headline" id="how-title">${t('how.title')}</h2>
          <p class="lead how-lead">${t('how.body')}</p>
        </div>

        <!-- Desktop horizontal architecture diagram -->
        <div class="how-diagram how-desktop" aria-label="${t('how.kicker')}">
          <div class="how-track-wrap" aria-hidden="true">
            <div class="how-connectors">
              <div class="how-connector">
                <span class="how-sync-label">${syncLabel}</span>
                <div class="how-sync-track" data-sync-dir="in">
                  <span class="how-sync-line"></span>
                  <span class="how-packet"></span>
                </div>
              </div>
              <div class="how-connector">
                <span class="how-sync-label">${syncLabel}</span>
                <div class="how-sync-track" data-sync-dir="out">
                  <span class="how-sync-line"></span>
                  <span class="how-packet"></span>
                </div>
              </div>
            </div>

            <div class="how-badges-row">
              ${nodes.map(node => `<div class="how-badge-col">
                <div class="how-badge${node.isPc ? ' is-pc' : ''}">${icon(node.icon)}</div>
              </div>`).join('')}
            </div>
          </div>

          <div class="how-cards-row">
            ${nodes.map(node => `<div class="how-card${node.isPc ? ' is-pc' : ''}" data-how-piece="${node.id}">
              <h3 class="how-card-title">${node.title}</h3>
              <p class="body how-card-body">${node.body}</p>
            </div>`).join('')}
          </div>
        </div>

        <!-- Mobile vertical architecture stack -->
        <div class="how-diagram how-mobile" aria-label="${t('how.kicker')}">
          ${nodes.map((node, index) => `${index > 0 ? `<div class="how-m-connector" aria-hidden="true">
            <div class="how-m-track" data-sync-dir="${index === 1 ? 'in' : 'out'}">
              <span class="how-m-line"></span>
              <span class="how-packet"></span>
            </div>
            <span class="how-sync-label">${syncLabel}</span>
          </div>` : ''}
          <div class="how-m-node">
            <div class="how-m-card${node.isPc ? ' is-pc' : ''}" data-how-piece="${node.id}">
              <div class="how-m-badge${node.isPc ? ' is-pc' : ''}">${icon(node.icon)}</div>
              <div class="how-m-content">
                <h3 class="how-card-title">${node.title}</h3>
                <p class="body how-card-body">${node.body}</p>
              </div>
            </div>
          </div>`).join('')}
        </div>

        <p class="how-note">
          <span>${t('how.tailscaleNote')}</span>
          <a class="how-note-link" href="${TAILSCALE_GUIDE_URL}" rel="noopener" target="_blank">
            <span>${t('how.tailscaleLink')}</span>
            ${icon('external')}
          </a>
        </p>
      </div>
    </section>`
  },

  animate(root, { mm }) {
    const header = root.querySelector<HTMLElement>('.how-header')
    const note = root.querySelector<HTMLElement>('.how-note')

    mm.add({ ...CONDITIONS, wide: '(min-width: 1024px)' }, context => {
      const { motion, wide: desktop } = context.conditions as Record<keyof typeof CONDITIONS | 'wide', boolean>

      if (!motion) {
        if (header) gsap.set(header.children, { autoAlpha: 1, y: 0 })
        if (note) gsap.set(note, { autoAlpha: 1, y: 0 })
        gsap.set(root.querySelectorAll('.how-packet'), { autoAlpha: 0 })
        gsap.set(root.querySelectorAll('.how-card, .how-badge, .how-m-node'), { autoAlpha: 1, y: 0 })
        return
      }

      if (header) {
        gsap.from(header.children, {
          y: 28,
          autoAlpha: 0,
          duration: 0.9,
          stagger: 0.08,
          ease: EASE.out,
          clearProps: 'transform,opacity',
          scrollTrigger: {
            trigger: header,
            start: 'top 85%',
            once: true
          }
        })
      }

      if (desktop) {
        const container = root.querySelector<HTMLElement>('.how-desktop')
        const badges = root.querySelectorAll<HTMLElement>('.how-badges-row .how-badge')
        const cards = gsap.utils.toArray<HTMLElement>('.how-cards-row .how-card', root)
        const tracks = gsap.utils.toArray<HTMLElement>('.how-sync-track', root)

        // Badges sit on the connector line, so they only fade (moving them would detach the line).
        gsap.from(badges, {
          autoAlpha: 0,
          duration: 0.6,
          stagger: 0.08,
          clearProps: 'opacity',
          scrollTrigger: { trigger: container, start: 'top 82%', once: true }
        })

        gsap.from(note ? [...cards, note] : cards, {
          y: 24,
          autoAlpha: 0,
          duration: 0.8,
          stagger: 0.08,
          ease: EASE.out,
          clearProps: 'transform,opacity',
          scrollTrigger: { trigger: container, start: 'top 82%', once: true }
        })

        const syncTl = gsap.timeline({ paused: true, repeat: -1, yoyo: true })
        for (const track of tracks) {
          const packet = track.querySelector<HTMLElement>('.how-packet')
          if (!packet) continue
          const distance = () => Math.max(0, track.clientWidth - packet.offsetWidth)
          const inward = track.dataset.syncDir === 'in'
          syncTl.fromTo(
            packet,
            { x: inward ? 0 : distance, autoAlpha: 0.9 },
            { x: inward ? distance : 0, autoAlpha: 1, duration: 2.6, ease: 'sine.inOut' },
            0
          )
        }

        ScrollTrigger.create({
          trigger: container,
          start: 'top bottom',
          end: 'bottom top',
          onEnter: () => syncTl.play(),
          onEnterBack: () => syncTl.play(),
          onLeave: () => syncTl.pause(),
          onLeaveBack: () => syncTl.pause(),
          onRefresh: () => syncTl.invalidate()
        })
      } else {
        const container = root.querySelector<HTMLElement>('.how-mobile')
        const mNodes = gsap.utils.toArray<HTMLElement>('.how-m-node', root)
        const tracks = gsap.utils.toArray<HTMLElement>('.how-m-track', root)

        gsap.from(note ? [...mNodes, note] : mNodes, {
          y: 22,
          autoAlpha: 0,
          duration: 0.75,
          stagger: 0.1,
          ease: EASE.out,
          clearProps: 'transform,opacity',
          scrollTrigger: { trigger: container, start: 'top 85%', once: true }
        })

        const syncTl = gsap.timeline({ paused: true, repeat: -1, yoyo: true })
        for (const track of tracks) {
          const packet = track.querySelector<HTMLElement>('.how-packet')
          if (!packet) continue
          const distance = () => Math.max(0, track.clientHeight - packet.offsetHeight)
          const inward = track.dataset.syncDir === 'in'
          syncTl.fromTo(
            packet,
            { y: inward ? 0 : distance, autoAlpha: 0.9 },
            { y: inward ? distance : 0, autoAlpha: 1, duration: 2.4, ease: 'sine.inOut' },
            0
          )
        }

        ScrollTrigger.create({
          trigger: container,
          start: 'top bottom',
          end: 'bottom top',
          onEnter: () => syncTl.play(),
          onEnterBack: () => syncTl.play(),
          onLeave: () => syncTl.pause(),
          onLeaveBack: () => syncTl.pause(),
          onRefresh: () => syncTl.invalidate()
        })
      }
    })
  }
}
