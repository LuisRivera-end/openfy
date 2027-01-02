<script setup lang="ts">
import { House, UsersRound, Search, Library, Heart, Download, Settings, Plus,
  Shuffle, Repeat, Repeat1, Volume1, Volume2, VolumeX, ListMusic, Maximize2, Minimize2, ChevronDown, ChevronUp, ChevronLeft, X, Check,
  MoreHorizontal, Disc3, Music2, Wifi, WifiOff, LoaderCircle, RefreshCw, Trash2, ArrowUp, ArrowDown,
  Headphones, FolderPlus, Upload, ArrowRight, MicVocal, CircleArrowDown, Pencil, ChevronRight, ArrowUpDown, Sparkles, Captions, Timer, Bookmark, BookmarkCheck,
  Palette, FileMusic, MonitorPlay, SlidersHorizontal, AudioWaveform, Keyboard, Monitor, HardDrive, Mail, Lightbulb, Smartphone, Clock, Sun, Moon, TriangleAlert, Info } from '@lucide/vue'
// Transport glyphs are solid and shared with the native app (scripts/create-native-icons.mjs).
import transport from '../../shared/transport-icons.json'
const props = withDefaults(defineProps<{ name: string; size?: number; morph?: boolean }>(), { size: 20, morph: false })
const appearance = useAppearanceStore()
// Custom stroked glyphs matching Lucide geometry (shuffleSmart matches desktop/Openfy.Windows/Views/Ui.Icons.cs).
const stroked: Record<string, string[]> = {
  shuffleSmart: [
    'm18 14 4 4-4 4',
    'm18 2 4 4-4 4',
    'M2 18h1.973a4 4 0 0 0 3.3-1.7l5.454-8.6a4 4 0 0 1 3.3-1.7H22',
    'M2 6h1.972a4 4 0 0 1 3.6 2.2',
    'M22 18h-6.041a4 4 0 0 1-3.3-1.8l-.359-.45',
    'M10 1.2 L10.9 3.1 L12.8 4 L10.9 4.9 L10 6.8 L9.1 4.9 L7.2 4 L9.1 3.1 Z',
  ],
}
const solid: Record<string, string[]> = transport
const icons: Record<string, typeof House> = {
  alert: TriangleAlert, info: Info, home: House, search: Search, library: Library, heart: Heart, download: Download, settings: Settings,
  plus: Plus, shuffle: Shuffle, friends: UsersRound,
  repeat: Repeat, repeatOne: Repeat1, volume: Volume2, volumeLow: Volume1, volumeMute: VolumeX, queue: ListMusic, expand: Maximize2, minimize: Minimize2,
  down: ChevronDown, chevronUp: ChevronUp, back: ChevronLeft, close: X, check: Check, more: MoreHorizontal, disc: Disc3,
  music: Music2, online: Wifi, offline: WifiOff, loading: LoaderCircle, refresh: RefreshCw,
  trash: Trash2, up: ArrowUp, arrowDown: ArrowDown, headphones: Headphones, folder: FolderPlus,
  upload: Upload, arrow: ArrowRight,
  lyrics: MicVocal, downloaded: CircleArrowDown, edit: Pencil, forward: ChevronRight, sort: ArrowUpDown, scenes: Sparkles, captions: Captions, timer: Timer, bookmark: Bookmark, bookmarked: BookmarkCheck,
  palette: Palette, fileMusic: FileMusic, monitorPlay: MonitorPlay, sliders: SlidersHorizontal, waveform: AudioWaveform,
  keyboard: Keyboard, monitor: Monitor, hardDrive: HardDrive, mail: Mail, lightbulb: Lightbulb, smartphone: Smartphone, clock: Clock, sun: Sun, moon: Moon,
}
</script>

<template>
  <Transition v-if="morph" name="icon-morph" :css="appearance.effectiveMotionUi">
    <svg v-if="solid[props.name]" :key="`solid-${props.name}`" v-bind="$attrs" class="lucide" :data-icon="props.name" xmlns="http://www.w3.org/2000/svg" :width="size" :height="size" viewBox="0 0 24 24" fill="currentColor" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" stroke-linecap="round" aria-hidden="true"><path v-for="d in solid[props.name]" :key="d" :d="d" /></svg>
    <svg v-else-if="stroked[props.name]" :key="`stroked-${props.name}`" v-bind="$attrs" class="lucide" :data-icon="props.name" xmlns="http://www.w3.org/2000/svg" :width="size" :height="size" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" stroke-linecap="round" aria-hidden="true"><path v-for="d in stroked[props.name]" :key="d" :d="d" /></svg>
    <component :is="icons[props.name] || Music2" v-else :key="`lucide-${props.name}`" v-bind="$attrs" :data-icon="props.name" :size="size" :stroke-width="1.8" aria-hidden="true" />
  </Transition>
  <svg v-else-if="solid[props.name]" class="lucide" :data-icon="props.name" xmlns="http://www.w3.org/2000/svg" :width="size" :height="size" viewBox="0 0 24 24" fill="currentColor" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" stroke-linecap="round" aria-hidden="true"><path v-for="d in solid[props.name]" :key="d" :d="d" /></svg>
  <svg v-else-if="stroked[props.name]" class="lucide" :data-icon="props.name" xmlns="http://www.w3.org/2000/svg" :width="size" :height="size" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" stroke-linecap="round" aria-hidden="true"><path v-for="d in stroked[props.name]" :key="d" :d="d" /></svg>
  <component :is="icons[props.name] || Music2" v-else :data-icon="props.name" :size="size" :stroke-width="1.8" aria-hidden="true" />
</template>
