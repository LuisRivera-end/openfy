# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Openfy is a single-user personal music library. One Node/Nitro server owns a SQLite library and serves two clients:

- a Nuxt 4 PWA (`app/`), used mainly from an iPhone over Tailscale, with offline downloads;
- a native Windows app (`desktop/`, .NET 10 / WinUI 3; a bounded, ephemeral `WebView2` is used solely for the annual Recap story modal) that launches and supervises that same Node server.

There are also standalone mobile clients, including a native iPhone app (`ios/`, Swift/SwiftUI, iOS 17+, `app.openfy.ios`) that searches and streams YouTube Music directly on the phone without the PC.

UI strings, error messages and everything in `docs/` are Spanish; code and code comments are English. Keep both conventions.

## Commands

Web / server (Node `^22.22.3 || ^24.15.0 || >=26`; `scripts/setup.ps1` installs a private Node under `%LOCALAPPDATA%\Openfy\runtime` and records it in `.openfy-runtime.json`, which the PowerShell scripts use instead of the global `node`):

```powershell
npm run dev          # Nuxt dev server on 127.0.0.1 (no offline/service-worker behaviour)
npm run build        # production build into .output/
npm start            # serve .output/ via scripts/serve.mjs, loopback only, reads .env
npm run typecheck    # nuxt typecheck (vue-tsc) — there is no separate lint script
npm test             # Vitest, tests/unit/**/*.test.ts
npm run test:e2e     # Playwright; needs `npm run build` first and `npx playwright install chromium webkit`
```

Single tests:

```powershell
npx vitest run tests/unit/range.test.ts
npx vitest run -t "part of the test name"
npx playwright test tests/e2e/home.spec.ts --project=chromium
```

Playwright projects are `chromium` and `mobile-webkit`. Each spec runs once per browser unless you pass `--project`. E2E runs serially against `tests/helpers/server.mjs` on `127.0.0.1:4175`, which fronts the built `.output/server/index.mjs` and serves synthetic YouTube audio over a real socket (WebKit's media stack bypasses Playwright routing).

Background server scripts: `scripts/start.ps1` / `scripts/stop.ps1` (PID in `.openfy.pid`, logs in `%LOCALAPPDATA%\Openfy\logs`). **Stop the server before building**: Windows locks the native `better-sqlite3` module while it is loaded. The default port is 3000; a local `.env` (`NITRO_PORT`, `OPENFY_DATA_DIR`, `OPENFY_ORIGIN`, `OPENFY_FFMPEG`) overrides it — see `.env.example`.

Scripts that need a running server: `npm run test:youtube` (real YouTube search/HEAD/range check) and `npm run test:audio` (imports synthetic tracks into the configured library).

Native Windows app:

Distinguish the installed app from workspace development before telling the user how to apply changes. The installed app uses its bundled `backend/.output`; `npm run build` only rebuilds the repository's `.output`. Reopening the installed app after that command does not deploy repository changes. When the user expects changes in their installed Windows app, use `scripts/package-desktop.ps1`: its normal local-feed workflow builds, verifies, installs, reopens, confirms the new backend build, and retires obsolete packages. Check the running executable path and `--workspace` argument when the active mode is unclear. For test packages, use an isolated `-FeedRoot` with `-NoInstall`.

```powershell
.\scripts\setup-desktop.ps1     # private .NET SDK 10.0.404, icons, nuxt build, Release build of Openfy.Windows
.\scripts\start-desktop.ps1     # runs the built Openfy.exe with --workspace <repo>
.\scripts\package-desktop.ps1   # self-contained publish + installer + update manifest in output/desktop
& "$env:LOCALAPPDATA\Openfy\development\dotnet\dotnet.exe" test desktop/Openfy.Tests -c Release
& "$env:LOCALAPPDATA\Openfy\development\dotnet\dotnet.exe" test desktop/Openfy.Audio.Tests -c Release
```

Add `--filter "FullyQualifiedName~ListeningTests"` for a single xUnit class. `Openfy.Audio.Tests` needs Windows, an audio output device and a built production backend (`.output/`).

`Openfy.exe` accepts `--data-dir`, `--state-dir` and `--port` to run against an isolated library, plus self-exiting checks that write a JSON report: `--startup-check <file>`, `--smoke-test <audio>`, `--youtube-test <videoId>`, `--listening-test <audio>`, `--visual-check <dir>`, `--visual-players <dir> --visual-fixtures <dir>` (fullscreen/mini/widget captures with the Direct3D background composited). Use those isolation flags for any native test run.

## Never touch the personal library

The real library lives in `%LOCALAPPDATA%\Openfy\data` (or `OPENFY_DATA_DIR`). All automated tests create temp directories and set `OPENFY_DATA_DIR` themselves; follow that pattern. A `.openfy-library.lock` allows only one server per data directory, so a running Openfy instance and a second server on the same data will conflict.

## Architecture

### Server (`server/`, Nitro `node-server` preset)

- `server/database/index.ts` opens SQLite (WAL) and applies hand-written, idempotent migrations keyed on `PRAGMA user_version` (currently 10). `schema.ts` is the Drizzle mapping only — it does not create tables. A schema bump must also update the migration test expectations and the `maxLibrarySchema`/`maxSchema` defaults in `scripts/package-desktop.ps1`, `server/utils/update-maintenance.ts`, `server/utils/desktop-bridge.ts` and `desktop/Openfy.Setup/Transaction.cs`.
- `server/middleware/private.ts` is the only access control: requests must target loopback or the exact `OPENFY_ORIGIN` host, and mutating requests are origin-checked. There is no login; exposure is delegated to Tailscale Serve, and `scripts/serve.mjs` forces `NITRO_HOST=127.0.0.1`.
- `server/plugins/library.ts` starts the background worker and the desktop bridge, and emits `libraryChanged` after mutating API calls.
- `server/utils/workers.ts` is a single-flight queue: imports first, then FLAC→AAC conversions (FFmpeg), then genre scans, then the loudness scan (EBU R128 via FFmpeg `ebur128`, `server/utils/loudness-scan.ts`; it never counts as busy work for updates and backs off 10 minutes after an unexpected failure). Conversions and the loudness scan are killed and re-queued while any client reports active playback (`POST /api/activity`). Work is event-driven via `wakeWorkers()`, not polled.
- YouTube Music goes through `youtubei.js` behind an adapter (`server/utils/youtube-*.ts`, `music-*.ts`). Player scripts are evaluated in a QuickJS sandbox (`youtube-evaluator.ts`). Audio is proxied with HTTP Range by `server/api/music/youtube/[videoId]/stream.ts` and is never written to disk or cached. Local and YouTube items share collections using ids of the form `youtube:<videoId>`.
- Lyrics resolution order and caching live in `server/utils/lyrics.ts` / `lrclib.ts` / `embedded-lyrics.ts`.
- Motion art (the album's looping video in the desktop Big Picture) is resolved, stored and served by the server: `server/utils/apple-motion.ts` (undocumented Apple Music web-player endpoint; any unexpected answer keeps the static cover) and `server/utils/motion-art.ts` (file cache under `motion-cache/`, no SQLite state; albums of local tracks and of songs downloaded to the PC are pinned, the rest is evicted over 1 GB). Clients only call `POST /api/motion/resolve` and play `/api/motion/<key>.mp4`; every web client, phones and the installed PWA included, requests it for the large cover of the expanded player unless the browser reports data saver or a cellular link. `OPENFY_MOTION_ART=off` stops every provider request (tests, and native check runs set it). See `docs/system/motion-art.md`.

### PWA (`app/`, `ssr: false`)

- `app/pages/[[...view]].vue` is a catch-all that renders home, library, favorites, downloads, settings and local album/artist/playlist detail from the first path segment; `search`, `most-played` and `music/{artist,album}/[id]` are separate pages.
- State is in Pinia stores (`app/stores/`). Library, favorites and playlists are server-owned and cached locally; queue, position, downloads, lyrics and unsynced listening sessions are per-device in IndexedDB via Dexie (`app/lib/local.ts`, Dexie version 3). Adding a Dexie version changes the native IndexedDB version (Dexie multiplies by 10), which the migration specs in `tests/e2e/lyrics.spec.ts` assert.
- `app/service-worker/sw.ts` (injectManifest) precaches the shell and serves downloaded `/api/assets/*` from the cache with Range support, but never caches implicitly while streaming: only the downloads store commits a file, after size and SHA-256 verification. Streams use `streamingAssetUrl` (`?stream=1`) and are not intercepted. Updates are coordinated in `app/service-worker/update.ts`; hidden tabs that never answer (iOS freezes them) do not block, and any tab whose controller changed without being prepared reloads itself once visible and idle. Desktop Chromium holds activation (and the `skipWaiting()` promise) after a controlled page has played local audio, until its lame-duck timeout; cause not identified, so `updates.spec.ts` covers update-while-playing on WebKit only. Never reload a page to force activation: the navigation reaches the retiring worker and is lost. Offline behaviour therefore only exists in a production build.
- One appearance is used throughout Windows and web/PWA. Web presentation lives in `app/assets/main.css`; native `Appearance.Apply` is unconditional and idempotent. Preserve the independent motion preference and compatibility with old session files.

### Native Windows app (`desktop/Openfy.slnx`)

- `Openfy.Core`: platform-neutral contracts, HTTP client, range/fragmented-MP4 streams, listening rules, update feed, session log.
- `Openfy.Windows`: the WinUI app. Views are built in C# code (`Views/MainWindow.*.cs` partials by area, helpers in `Views/Ui.cs`), with a single `MainViewModel`; audio is NAudio/WASAPI (`Audio/`), reactive backgrounds are Direct3D 11 (`Graphics/`).
- `Openfy.Setup`: the installer/updater, which embeds the published app as a zip payload and performs a transactional replace with library backup.
- `Services/BackendHost.cs` spawns Node inside a Job Object, creates a random current-user-only named pipe, waits for the `ready` greeting, verifies the instance id over `GET /api/status`, and restarts the backend on crashes. In `--workspace` mode it uses the repo's `.output`, `.env` and `.openfy-runtime.json`; installed, it uses the bundled `backend/` and `%LOCALAPPDATA%\Openfy\configuration.env`.
- Ordinary data flows over the same HTTP API the PWA uses. The pipe (`server/utils/desktop-bridge.ts`, newline-delimited JSON) carries only what must not be on HTTP: resolving an asset to an absolute path, importing filesystem paths, artwork preparation, change subscriptions, update maintenance and shutdown. Absolute paths must not be added to HTTP responses.

### iOS app (`ios/`)

- Standalone native iPhone app (Swift/SwiftUI, iOS 17+, `app.openfy.ios`) that searches and plays YouTube Music directly on the phone, including background/lock-screen playback, without a PC; includes a local SQLite library (`LibraryDatabase` via GRDB SPM package, migrations `v1-library`…`v5-listening-index`), favorites/playlists, unlimited M4A offline downloads, local file import (`mp3`/`m4a`/`aac`/`flac`), listening telemetry, synced/word-by-word lyrics (embedded, LRCLIB, YouTube), Colorful themes (Clásico, Glass, Clay, Minimal), Home screen, LAN pairing/sync with Windows (QR, Bonjour `_openfy._tcp` + code, manual IP, SPKI TLS pin, Keychain token), Spotify export import (`ZIPFoundation` via SPM), and Mixup (crossfade, AutoMix, smart shuffle and the «Cruce» cover-mix scene in `Mix/MixScene.swift` + `UI/MixCrossSceneView.swift` in portrait and landscape, with rotation limited to the expanded player via `App/OrientationLock.swift`). iOS includes the 10-band equalizer and loudness normalization (`Playback/AudioEffects*.swift`, `MTAudioProcessingTap`), with system Liquid Glass in Clásico and Glass from iOS 26; the annual Recap uses `WKWebView` + `WKURLSchemeHandler` (`openfy-recap://app/`, `ios/Openfy/Recap/`) with the bundled `recap-player` (`ios/build/recap-player/`, built by `scripts/build-recap-player.mjs`, pending macOS/Xcode CI verification), while music videos remain unimplemented.
- Reuses `android/provider-js` unchanged: `scripts/build-ios-provider.mjs` bundles it into `ios/build/provider/`, executed in `JavaScriptCore` (`ios/Openfy/Provider/ProviderRuntime.swift`), while `__decipher` runs inside vendored QuickJS-ng v0.18.0 (`ios/third-party/quickjs-ng/`, MIT, 1 s timeout) with the same host allowlist, 16 MiB response cap and timeouts as Android. Audio streams via `AVAssetResourceLoaderDelegate` (`openfy-yt://<videoId>`, ≤ 1 MiB chunks, single URL refresh, never written to disk), and `Mix/StreamMixAnalyzer` decodes streaming head/tail ranges in memory for AutoMix and never writes to disk.
- For native iPhone tests from Windows, follow the [Appium and WebDriverAgent guide](docs/platforms/ios/iphone-appium.md). The local USB smoke test checks the installed build, foreground state and accessible buttons. Validate playback separately and keep the Xcode checks in GitHub Actions.
- The Xcode project is generated from `ios/project.yml` with XcodeGen (`.xcodeproj` is not committed) and built/tested only on macOS in `.github/workflows/ios.yml` (`ios/OpenfyTests`). The workflow also runs the "Capturas iOS" job (`macos-26`, Xcode 26.6) using `ios/OpenfyUITests` (`-openfyScreenshots YES`, in-memory library) to verify iOS 26 simulator screenshots. On Windows, verify the bundling and AltStore Source scripts with `npx vitest run tests/unit/altstore-source.test.ts tests/unit/ios-provider-bundle.test.ts`.
- Distributed as an ad-hoc-signed `.ipa` (no certificate; AltServer needs the entitlements blob) through an AltStore Source at `https://luisrivera-end.github.io/openfy/source.json` (`ios/scripts/source-entry.mjs`, `site/scripts/build-altstore-source.mjs`, compatible with AltStore Classic, SideStore and LiveContainer). After creating a release, publish the `.ipa` with `gh workflow run ios.yml --ref dev -f tag=<tag> -f publish=true`. See `docs/platforms/ios/ios-native.md`.

### Contracts shared between TypeScript and .NET

Several rules are implemented twice and pinned by fixtures in `tests/fixtures/*-contract.json` that both Vitest and xUnit load: playback/queue snapshots (`shared/utils/playback.ts`, `queue.ts` ↔ `Openfy.Core/Contracts.cs`), listening/90 % play counting (`shared/utils/telemetry.ts` ↔ `Openfy.Core/Listening.cs` ↔ iOS `Library/ListeningClock.swift`, `listening-contract.json`), lyrics matching (`shared/utils/lyrics.ts` ↔ `Openfy.Core/LyricsMatching.cs` ↔ iOS `Lyrics/LyricsMatching.swift`), the per-word lyrics rule (`activeLyricsWord` ↔ `RenderPolicy.ActiveLyricsWord` ↔ iOS `Lyrics/LyricsActive.swift`, `lyrics-contract.json`), the ambient artwork grading (`shared/utils/ambient.ts` ↔ `Openfy.Core/Ambient.cs`, whose GLSL in `app/lib/ambient-gl.ts` and HLSL in `Graphics/ReactiveSurface.cs` are twins), the expanded-player layout (`shared/utils/immersive.ts` ↔ `Openfy.Core/Immersive.cs`), the Colorful palette and Lila Clay tinted chrome on album/artist pages (`shared/utils/palette.ts` ↔ iOS `Theme/Palette.swift`, `palette-contract.json`; `shared/utils/clay-tint.ts` ↔ `Openfy.Core/ClayTint.cs` ↔ Android `ui/ClayTint.kt` ↔ iOS `Theme/ClayTint.swift`, `clay-tint-contract.json`), LAN sync (`shared/utils/lan-sync.ts` ↔ iOS `Sync/PairingPayload.swift`, `lan-sync-contract.json`), Mixup analysis (`shared/utils/mix-analysis.ts` ↔ iOS `Mix/MixAnalysis.swift`, `mix-contract.json`) the music-video playback sync (`shared/utils/music-video.ts` ↔ `Openfy.Core/MusicVideo.cs` ↔ Android `playback/MusicVideoSync.kt`, `music-video-contract.json`), the «Cruce» AutoMix/Crossfade cover scene (`shared/utils/mix-scene.ts` ↔ `Openfy.Core/MixScene.cs` ↔ Android `ui/MixScene.kt` ↔ iOS `Mix/MixScene.swift`, `mix-scene-contract.json`, generated by xUnit with `OPENFY_WRITE_MIX_SCENE_FIXTURE=1`; its crossfader text in `mix-describe-contract.json`), search suggestions (`shared/utils/search-suggestions.ts` ↔ `Openfy.Core/SearchSuggestions.cs` ↔ Android `ui/SearchSuggestions.kt`, `search-suggestions-contract.json`) and the Recap player bridge (`recap-player/src/bridge/protocol.ts` ↔ `Openfy.Core/RecapBridge.cs` ↔ Android `recap/RecapBridge.kt` ↔ iOS `Recap/RecapBridge.swift`, `recap-bridge-contract.json`, `RECAP_BRIDGE_PROTOCOL = 1`). The pipe protocol version is `DESKTOP_PROTOCOL` in `shared/types/desktop.ts` and `Contracts.Protocol`. Change both sides and the fixture together.

### Versioning and packaging

`package.json` `version` is the single source: `nuxt.config.ts` exposes it with `OPENFY_BUILD`, and `Directory.Build.props` parses it for the .NET assemblies. `package-desktop.ps1` gives each build a unique number and temporary directories: native publish/staging under `%TEMP%\Openfy\builds`, web output on the workspace volume under `output/web-build-*`. It runs the published exe's startup check from another working directory, publishes the installer and manifest to the local feed (`%LOCALAPPDATA%\Openfy\updates\feed`), and normally updates the existing installation. After verification it retains the current installer and small reports in `output/desktop`, retires obsolete packages, and removes its temporary directories. `-FeedRoot` targets an isolated feed; pair it with `-NoInstall` for QA. See `docs/platforms/windows/performance-and-builds.md`. Do not delete another active build's outputs or identify the process that removed a shared `.output` without evidence.

Every version bump needs its "Novedades" entry in `shared/release-notes.json` (Spanish text, newest first; see `docs/general/release-notes.md`). The PWA bundles it and `Openfy.Core` embeds it; each client shows, once, every entry newer than the version it last saw (`openfy-release-seen` in `localStorage`, `release-notes.json` in the desktop state directory). The selection rule (`shared/utils/release-notes.ts` ↔ `Openfy.Core/ReleaseNotes.cs`) is pinned by `tests/fixtures/release-notes-contract.json`. Vitest and `package-desktop.ps1` refuse a version without an entry.

### Branches and pull requests

The GitHub repository (`LuisRivera-end/openfy`, public) uses two long-lived branches, enforced by repository rulesets (`gh api repos/LuisRivera-end/openfy/rulesets`):

- `dev` is the default branch and where all work lands. Pull requests always target `dev`. The repository admin may push to it directly; everyone else goes through a pull request. Deleting it and force-pushing are blocked.
- `main` only receives accepted releases, through a pull request from `dev` that the owner merges. Nobody pushes to it directly, the admin included (no bypass), and it cannot be deleted or force-pushed. The required status check `Solo dev hacia main` comes from `.github/workflows/pr-base.yml`, a `pull_request_target` workflow that never checks out PR code and closes, with a Spanish comment, any PR to `main` whose head is not this repository's `dev`.

Work locally on `dev` (tracking `origin/dev`) and never push to `main`. Publish a release with `gh pr create --base main --head dev`. Do not change the rulesets, the default branch or that workflow unless the user asks.

## Diagnostics

For failures involving requests, artwork, native↔Node communication or startup, read `docs/system/session-diagnostics.md` first. The native app writes per-session `native.jsonl` and `backend.jsonl` under `%LOCALAPPDATA%\Openfy\desktop\session-logs\`; they are wiped on the next real launch, so copy both before restarting if the evidence matters. Do not attribute a cause the logs do not show. Persistent Node and native error logs are separate, in `%LOCALAPPDATA%\Openfy\logs`.

Logging must never include signed stream URLs, tokens, query strings or request/response bodies, and a logging failure must never block playback.

## Conventions worth knowing

- `.ps1` files are UTF-8 with BOM and CRLF (`.editorconfig`); Windows PowerShell 5.1 misreads the Spanish strings otherwise.
- `docs/` is categorized in `docs/README.md` into `docs/platforms/` (Windows, Android, Web/PWA, Linux, Site), `docs/system/` (backend, diagnostics, streaming, downloads, lyrics, motion art, telemetry), `docs/general/` (cross-platform design direction `design.md`, `home-design.md`, themes, audits, history) and `docs/superpowers/` (dated specs and plans); `docs/platforms/windows/native-design-parity.md` tracks native parity where web CSS is the visual reference. Physical-iPhone checks listed there as pending cannot be claimed from emulated WebKit runs.
- Generated output (`output/`, `.output/`, `.nuxt/`, `**/bin`, `**/obj`) is ignored and safe to regenerate; `output/desktop` installers and the update feed are release artifacts.

## Android emulators

Before using an Android emulator, or reporting that one could not connect, follow `docs/platforms/android/android-emulators.md` (SDK at `D:\SDK`, AVDs `Openfy_API29`, `Medium_Phone_API_37.0`, `Pixel_7_Pro`; launch detached, wait for `sys.boot_completed`, step-by-step diagnosis).
