export function useReleaseLabel() {
  const release = useRuntimeConfig().public.release
  const { t } = useI18n()
  return (version = release.version) => release.channel === 'beta' && version === release.version
    ? t('releaseNotes.betaVersion', { version })
    : version
}
