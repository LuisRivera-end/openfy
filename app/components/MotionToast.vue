<script setup lang="ts">
const props = withDefaults(defineProps<{ embedded?: boolean }>(), { embedded: false })
const player = usePlayerStore()
const appearance = useAppearanceStore()
const phone = usePhone()
const { toast } = useMotionToast()
const visible = computed(() => !!toast.value && !phone.value && appearance.effectiveMotionUi && (props.embedded ? player.expanded : !player.expanded))
</script>

<template>
  <Teleport to="body" :disabled="embedded">
    <Transition name="motion-toast" :css="appearance.effectiveMotionUi">
      <div
        v-if="visible"
        class="motion-toast glass"
        :class="{ 'in-immersive': embedded }"
        aria-hidden="true"
      >
        <OIcon v-if="toast?.icon" :name="toast.icon" :size="16" />
        <span>{{ toast?.message }}</span>
      </div>
    </Transition>
  </Teleport>
</template>
