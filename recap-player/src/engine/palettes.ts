import type { StoryTone } from '../core/format'

export interface TonePalette {
  bgTop: string
  bgMid: string
  bgBot: string
  bgOrb: string
  surface: string
  surfaceRaised: string
  border: string
  hairline: string
  text: string
  textMuted: string
  accent: string
  accentAlt: string
  barMuted: string
  onAccent: string
}

export const TONE_PALETTES: Readonly<Record<StoryTone, TonePalette>> = {
  emerald: {
    bgTop: '#166b5b',
    bgMid: '#0c3d38',
    bgBot: '#081c22',
    bgOrb: '#472882',
    surface: '#0f3b37',
    surfaceRaised: '#15524c',
    border: '#6ee7c8',
    hairline: '#ffffff30',
    text: '#ffffff',
    textMuted: '#dcf7ef',
    accent: '#6cf5ba',
    accentAlt: '#d5c4ff',
    barMuted: '#76c9b4',
    onAccent: '#062216',
  },
  violet: {
    bgTop: '#5829a8',
    bgMid: '#2d1666',
    bgBot: '#11092b',
    bgOrb: '#14635c',
    surface: '#281557',
    surfaceRaised: '#391f78',
    border: '#b99eff',
    hairline: '#ffffff30',
    text: '#ffffff',
    textMuted: '#ebe3ff',
    accent: '#6cf5ba',
    accentAlt: '#d9c8ff',
    barMuted: '#b4a1f5',
    onAccent: '#0a1f15',
  },
  indigo: {
    bgTop: '#2841b8',
    bgMid: '#16246e',
    bgBot: '#090f33',
    bgOrb: '#4d228f',
    surface: '#172469',
    surfaceRaised: '#203187',
    border: '#8cb2ff',
    hairline: '#ffffff30',
    text: '#ffffff',
    textMuted: '#e0ebff',
    accent: '#8ce5ff',
    accentAlt: '#d5c4ff',
    barMuted: '#80a5ff',
    onAccent: '#081c29',
  },
  crimson: {
    bgTop: '#912147',
    bgMid: '#4f1128',
    bgBot: '#1d0610',
    bgOrb: '#5e1966',
    surface: '#451124',
    surfaceRaised: '#611833',
    border: '#ff9bb8',
    hairline: '#ffffff30',
    text: '#ffffff',
    textMuted: '#ffe0e8',
    accent: '#ffb8a1',
    accentAlt: '#ffd6e4',
    barMuted: '#f58cb0',
    onAccent: '#29090d',
  },
  forest: {
    bgTop: '#1b6b33',
    bgMid: '#0f3d1e',
    bgBot: '#061a0d',
    bgOrb: '#124c5c',
    surface: '#113b1e',
    surfaceRaised: '#185229',
    border: '#7ee695',
    hairline: '#ffffff30',
    text: '#ffffff',
    textMuted: '#dffae5',
    accent: '#c2f768',
    accentAlt: '#78f5ad',
    barMuted: '#72cf89',
    onAccent: '#0c2105',
  },
  amber: {
    bgTop: '#943c14',
    bgMid: '#542009',
    bgBot: '#210b03',
    bgOrb: '#701f3b',
    surface: '#471c09',
    surfaceRaised: '#66280d',
    border: '#ffab73',
    hairline: '#ffffff30',
    text: '#ffffff',
    textMuted: '#ffe5d4',
    accent: '#ffcb77',
    accentAlt: '#ffe2b3',
    barMuted: '#f29a63',
    onAccent: '#291403',
  },
  ocean: {
    bgTop: '#106482',
    bgMid: '#0c3852',
    bgBot: '#181445',
    bgOrb: '#4e2a8c',
    surface: '#0d384f',
    surfaceRaised: '#144d6b',
    border: '#73d7f5',
    hairline: '#ffffff30',
    text: '#ffffff',
    textMuted: '#dcf4fc',
    accent: '#5ef2cb',
    accentAlt: '#d0bfff',
    barMuted: '#7cc4eb',
    onAccent: '#05241c',
  },
  signature: {
    bgTop: '#166b5b',
    bgMid: '#103242',
    bgBot: '#1b1140',
    bgOrb: '#5528a3',
    surface: '#123e42',
    surfaceRaised: '#164f4d',
    border: '#78f0c8',
    hairline: '#ffffff30',
    text: '#ffffff',
    textMuted: '#dcf7ef',
    accent: '#6cf5ba',
    accentAlt: '#d5c4ff',
    barMuted: '#76c9b4',
    onAccent: '#062216',
  },
}

/** Applies the `--story-*` CSS custom properties and `data-story-tone` attribute for a story tone. */
export function applyToneVars(el: HTMLElement, tone: StoryTone): void {
  const palette = TONE_PALETTES[tone]
  el.dataset.storyTone = tone
  el.style.setProperty('--story-bg-top', palette.bgTop)
  el.style.setProperty('--story-bg-mid', palette.bgMid)
  el.style.setProperty('--story-bg-bot', palette.bgBot)
  el.style.setProperty('--story-bg-orb', palette.bgOrb)
  el.style.setProperty('--story-surface', palette.surface)
  el.style.setProperty('--story-surface-raised', palette.surfaceRaised)
  el.style.setProperty('--story-border', palette.border)
  el.style.setProperty('--story-hairline', palette.hairline)
  el.style.setProperty('--story-text', palette.text)
  el.style.setProperty('--story-text-muted', palette.textMuted)
  el.style.setProperty('--story-accent', palette.accent)
  el.style.setProperty('--story-accent-alt', palette.accentAlt)
  el.style.setProperty('--story-bar-muted', palette.barMuted)
  el.style.setProperty('--story-on-accent', palette.onAccent)
}
