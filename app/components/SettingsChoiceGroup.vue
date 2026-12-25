<script setup lang="ts">
export interface SettingsChoiceOption {
  value: string
  label: string
}

const props = withDefaults(defineProps<{
  modelValue: string
  options: readonly SettingsChoiceOption[]
  ariaLabel?: string
  ariaLabelledby?: string
  ariaDescribedby?: string
  disabled?: boolean
  testId?: string
}>(), {
  ariaLabel: undefined,
  ariaLabelledby: undefined,
  ariaDescribedby: undefined,
  disabled: false,
  testId: undefined,
})

const emit = defineEmits<{
  'update:modelValue': [value: string]
}>()

const buttons: HTMLButtonElement[] = []
function setButton(element: unknown, index: number) {
  if (element instanceof HTMLButtonElement) buttons[index] = element
}

function choose(value: string) {
  if (props.disabled || value === props.modelValue) return
  emit('update:modelValue', value)
}

function onKeydown(event: KeyboardEvent, index: number) {
  const step = ({ ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 } as Record<string, number | undefined>)[event.key]
  if (!step || props.disabled || !props.options.length) return
  event.preventDefault()
  const next = (index + step + props.options.length) % props.options.length
  const option = props.options[next]
  if (!option) return
  emit('update:modelValue', option.value)
  buttons[next]?.focus()
}
</script>

<template>
  <div
    class="settings-choice-group"
    role="radiogroup"
    :aria-label="ariaLabel"
    :aria-labelledby="ariaLabelledby"
    :aria-describedby="ariaDescribedby"
    :aria-disabled="disabled || undefined"
    :data-testid="testId"
  >
    <button
      v-for="(option, index) in options"
      :key="option.value"
      :ref="el => setButton(el, index)"
      type="button"
      role="radio"
      class="settings-choice-chip"
      :class="{ 'is-selected': modelValue === option.value }"
      :aria-checked="modelValue === option.value"
      :tabindex="modelValue === option.value ? 0 : -1"
      :disabled="disabled"
      :data-value="option.value"
      @click="choose(option.value)"
      @keydown="onKeydown($event, index)"
    >
      <OIcon v-if="modelValue === option.value" name="check" :size="14" class="settings-choice-check" />
      <span>{{ option.label }}</span>
    </button>
  </div>
</template>
