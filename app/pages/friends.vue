<script setup lang="ts">
// Existing profile and playlist links open the same panel as the toolbar.
useHead({ title: 'Amigos · Openfy' })
</script>
<template>
  <HomePage v-if="!Object.keys($route.query).length && !$route.hash"/>
  <div v-else/>
</template>
