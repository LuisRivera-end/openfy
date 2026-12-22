// Both mobile clients share format preparation, access handling and the provider cache.
import '../../android/provider-js/android'
import { preferDirectAudio } from '../../server/utils/youtube-music'

// JavaScriptCore can use complete AAC resources without downloading a player script.
// No cookie, account, SDK cache or session is persisted by this switch.
preferDirectAudio()
