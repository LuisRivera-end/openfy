/**
 * Reserved custom-preset names. Kept apart from `equalizer.ts` so the DSP rules import no JSON
 * (Playwright specs load `equalizer.ts` directly).
 */
import esMX from '../locales/es-MX.json'
import enUS from '../locales/en-US.json'
import { EQ_PRESETS, presetNameTaken } from './equalizer'

type NameTree = { settings?: { equalizer?: { manual?: string, presets?: Record<string, string> } } }

/** Names a custom preset may not take: built-in presets and the "manual" label, in every language. */
export function reservedPresetNames(): string[] {
  const names = new Set<string>(EQ_PRESETS.map(preset => preset.name))
  for (const tree of [esMX, enUS] as NameTree[]) {
    const equalizer = tree.settings?.equalizer
    if (equalizer?.manual) names.add(equalizer.manual)
    for (const label of Object.values(equalizer?.presets ?? {})) names.add(label)
  }
  return [...names]
}

/** `presetNameTaken` against the reserved names of every language. */
export const isPresetNameTaken = (name: string, customPresets: readonly { id: string, name: string }[], exceptId?: string) =>
  presetNameTaken(name, customPresets, reservedPresetNames(), exceptId)
