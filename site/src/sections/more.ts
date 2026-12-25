import type { SectionModule } from '../types'
import { icon, type IconName } from '../lib/icons'
import { since } from '../lib/since'
import { CONDITIONS, EASE, gsap } from '../lib/motion'
import './more.css'

interface Card { icon: IconName; title: string; body: string; since?: string }

/** Heading plus a grid of cards: "In the car" and "More features" share it. */
const cardSection = (id: 'car' | 'more'): SectionModule => ({
  render: t => `<section class="more block" id="${id}" aria-labelledby="${id}-title">
    <div class="wrap">
      <div class="more-head center">
        <p class="kicker">${t(`${id}.kicker`)}</p>
        <h2 class="headline" id="${id}-title">${t(`${id}.title`)}</h2>
        <p class="lead center">${t(`${id}.body`)}</p>
      </div>
      <ul class="more-grid more-grid-${id}">${t.list<Card>(`${id}.items`).map(card => `<li class="more-card">
        <div class="more-icon" aria-hidden="true">${icon(card.icon)}</div>
        <div><h3>${card.title}${card.since ? ` ${since(card.since)}` : ''}</h3><p class="body">${card.body}</p></div></li>`).join('')}
      </ul>
    </div>
  </section>`,
  animate(root, { mm }) {
    mm.add(CONDITIONS, context => {
      if (!context.conditions?.motion) return
      gsap.from(root.querySelectorAll('.more-card'), {
        y: 32, autoAlpha: 0, duration: 0.8, ease: EASE.out, stagger: 0.08,
        scrollTrigger: { trigger: root.querySelector('.more-grid'), start: 'top 85%', once: true }
      })
    })
  }
})

export const car = cardSection('car')
export const more = cardSection('more')
