<script setup lang="ts" generic="T extends string">
const props = defineProps<{
  modelValue: T
  items: readonly T[]
  label: string
  prefix: string
  labels: string
}>()
const emit = defineEmits<{ 'update:modelValue': [value: T] }>()
const { t } = useI18n()

function move(event: KeyboardEvent, index: number) {
  const step = ({ ArrowLeft: -1, ArrowRight: 1, ArrowUp: -1, ArrowDown: 1 } as Record<string, number>)[event.key]
  if (!step) return
  event.preventDefault()
  event.stopPropagation()
  const next = (index + step + props.items.length) % props.items.length
  emit('update:modelValue', props.items[next]!)
  const group = (event.currentTarget as HTMLElement).parentElement
  group?.querySelectorAll('button')[next]?.focus()
}
</script>

<template>
  <div class="scene-field">
    <span>{{ label }}</span>
    <div class="scene-options" role="radiogroup" :aria-label="label">
      <button
        v-for="(item, index) in items" :key="item" type="button" role="radio"
        :data-testid="prefix + '-' + item" :data-choice="item"
        :aria-checked="item === modelValue" :tabindex="item === modelValue ? 0 : -1"
        @click="emit('update:modelValue', item)" @keydown="move($event, index)"
      >
        <slot :item="item" />
        {{ t('player.scenesStudio.' + labels + '.' + item) }}
      </button>
    </div>
  </div>
</template>
