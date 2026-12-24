<script setup lang="ts">
const { t } = useI18n()
const search = useSearchStore()
</script>

<template>
  <section class="recent-searches" aria-labelledby="recent-searches-title">
    <div class="section-heading"><h2 id="recent-searches-title">{{ t('search.recentTitle') }}</h2><button class="recent-clear" @click="search.clearRecent">{{ t('search.clearRecent') }}</button></div>
    <ul>
      <li v-for="term in search.recent" :key="term">
        <button class="recent-term" :aria-label="t('search.suggestionItem', { term })" @click="search.pick(term)"><OIcon name="search" :size="18" /><span>{{ term }}</span></button>
        <button class="icon-button" :aria-label="t('search.removeRecent', { term })" @click="search.removeRecent(term)"><OIcon name="close" :size="18" /></button>
      </li>
    </ul>
  </section>
</template>

<style scoped>
.recent-searches ul { list-style: none; margin: 0; padding: 0; }
.recent-searches li { display: flex; align-items: center; gap: 8px; }
.recent-term { flex: 1; min-width: 0; min-height: 44px; display: flex; align-items: center; gap: 12px; text-align: start; }
.recent-term span { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.recent-term svg { flex: none; color: var(--muted); }
.recent-clear { color: var(--muted); min-height: 44px; padding-inline: 8px; font-size: 13px; }
@media (hover: hover) { .recent-term:hover span, .recent-clear:hover { color: var(--text); text-decoration: underline; } }
</style>
