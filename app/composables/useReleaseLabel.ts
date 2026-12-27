export function useReleaseLabel() {
  const release = useRuntimeConfig().public.release
  const { t } = useI18n()
  return (version = release.version) => release.stage === 'pre-release' && version === release.version
    ? t('releaseNotes.preReleaseVersion', { version })
    : version
}
