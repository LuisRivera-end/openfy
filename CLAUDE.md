# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Openfy is a local personal music library with optional, separately hosted social accounts. One Node/Nitro server owns a SQLite library and serves two clients:

- a Nuxt 4 PWA (`app/`), used mainly from an iPhone over Tailscale, with offline downloads;
- a native Windows app (`desktop/`, .NET 10 / WinUI 3; bounded local `WebView2` surfaces for the annual Recap story and Big Picture Scenes) that launches and supervises that same Node server.

Two standalone mobile clients search, stream and download YouTube Music on the phone without the PC, and optionally sync with Windows over the LAN:

- a native Android app (`android/`, Kotlin/Compose, API 29+, `app.openfy.android`);
- a native iPhone app (`ios/`, Swift/SwiftUI, iOS 17+, `app.openfy.ios`).

A native Mac app (`macos/`, SwiftUI/AppKit, macOS 14+, `app.openfy.macos`, 1.0.0 beta) compiles the iOS engine from `ios/Openfy` with its own window and pages. It also works without the PC and pairs with the iPhone through Openfy Link.

Shared pieces live in `shared/` (types, rules, themes, locales), `recap-player/` (Recap stories, embedded by every client) and `mobile/recognition/` (Rust song fingerprinting for both phones). `site/` is the independent public landing page, and `packaging/linux/` packages the server and PWA as a systemd user service; there is no native Linux client.

Spanish is the source language for UI strings, error messages and everything in `docs/`; code and code comments are English. The clients are also localized to English: web, Windows and Android share `shared/locales/{es-MX,en-US}.json` (add every key to both), while iOS and macOS share `ios/Openfy/Resources/{es,en}.lproj/Localizable.strings`.

[AGENTS.md](AGENTS.md) holds the mandatory test matrix per area and what a delivery must report; follow it for every change.

## Openfy Social

In `scripts/configure-social.mjs`, `--check` and `--write` run offline. Only `--verify` calls a configured instance. Run `scripts/test-social-d1.mjs <miniflare> --browser` with Node to exercise the local Worker and simulated identity providers. Also run with `--firebase-google --browser` for the pilot's managed flow (`GOOGLE_AUTH_MODE = "firebase"`). Keep the public support email separate from the verified moderator UID. Keep local tests off the public service.

Keep Friends navigation and profile banners in WinUI. The existing Node process loads the shared controller through `Assets/Social/pipe.mjs`. After building the Windows social assets run `node scripts/test-windows-social.mjs`. Android runs the same session in QuickJS (`social/android/`, `provider/SocialRuntime.kt`) under a Compose UI (`social/*.kt`). All ten forms are native in every app and none may open a web page. Native forms live in `social/native/forms/`: a presenter owns the rules and publishes nodes, and each app lists the forms it draws in `init.forms`. Change a node in every app at once. After changing `social/windows/`, `social/android/` or that engine also run `node scripts/test-android-social.mjs`. On iOS, `AppServices.social` owns the only Friends session. `SocialRuntime.swift` runs `social/ios/session.ts` in JavaScriptCore with the host functions of `social/android/platform.js`. Keep both hosts in step and check `FriendsTests`. `social/native/main.ts` is the only packaged page. It opens once, never on screen, to move records of older versions. Run `tests/e2e/social-records.spec.ts` after changing it. `social/windows/node.ts` also decodes the QR samples of the Windows scanner. Never log pipe messages or protected records. See the [Windows test guide](docs/platforms/windows/performance-and-builds.md) for `--social-banner`, `--social-layout`, `--social-resume` and `--social-measure`.

On macOS, Friends lives in `macos/Openfy/Social/`: native views over the same session (`social/mac/session.ts` in JavaScriptCore) and a WKWebView only while a form is open. Tests and generated libraries must keep using `SocialRehearsal.origin`, because the session falls back to the public service when no origin is set. Build with `node scripts/build-social.mjs macos/build/social`, start `scripts/social-local.mjs --test --memory` before `MacSocialTests`, and run the `amigos` stability group after changing views or forms.

On Windows, run `--social-check --social-test-port 4188` with isolated directories and the local test service to check the sidebar profile actions and sign-out. Add `--social-capture` to save both views in the test state directory. Choose a free backend `--port` when the installed app is running.

After building the web app, run `node scripts/preview-social.mjs --test --check` to verify access and a playlist rename across two temporary libraries. Drop `--check` for an interactive preview with two fictitious accounts. For an isolated build, point `OPENFY_TEST_SERVER` to its generated `server/index.mjs` for the preview or `bench-social.mjs`.

Share the event protocol in `social/client/live.ts`, `social/service/live.ts` and the `events` fixture. Keep the SQLite migration and LIVE binding. Run `node scripts/test-social-d1.mjs <miniflare> --firebase-google --events --playlists` and `--events --day --media --hours=1` locally. Add `--previous-client` to check older apps against the current service and `--extended` to measure app returns, library changes and photos. Keep the session in the `text/plain` body to avoid preflights and never log bodies. Apply `schema.sql` before deploying a Worker that reads `social_usage`. Do not add HTTP polling as fallback or send credentials in URLs or cross-tab messages.

Run `node scripts/bench-social.mjs --test` for a synthetic registration, profile and publishing measurement. Use `node scripts/test-social-d1.mjs <miniflare> --playlists` for requests, JSON bytes, storage and D1 rows. Keep the `sharing` and `playlistCache` contract in sync across all four clients. Revalidate on open, resume, play and copy. Cache only metadata and limit the shared catalog to songs in published lists.

Preserve the shared `friendsPanel` contract. The right drawer keeps the current profile or editor mounted (`friendsPanel.keepsPage`) and follows the visible profile palette (`friendsPanel.profilePalette`). Test `friendsPanel.styles` in Classic, Glass, Clay and Minimal. Check `friendsPanel.contrast` on light and dark banners. Use `profileClayTint` to preserve the Social background in Clay. Check shortcuts outside fields and dialogs. Keep local PC pairing independent from account sessions. Sharing a playlist from a profile opens a dialog and restores focus on close.

Keep `profileSong` catalog-only and tap-to-play. Preserve integer `anthem.start`, the 30-second cap, the main queue and manual overrides. Check native `searchSongs`, `preview`, `scrubPreview`, `previewProgress` and `stopPreview`. Test profile colors across the entire shell and their removal on exit in `tests/e2e/social.spec.ts` and Windows `--social-check --social-capture`.

See [Amigos](docs/system/social.md) and `tests/fixtures/social-contract.json`. All four clients use `social/client/` and `social/shared/`. The Worker and D1 database in `social/service/` remain separate from the player's SQLite database. Keep the account optional, exclude imported files, enforce audiences server-side and use free plans without billing. Only use fictitious identities with `node scripts/social-local.mjs --test --memory`.

Run `vue-tsc -p social --noEmit`, the Social tests and `tests/e2e/social.spec.ts`. Also run `node scripts/build-social.mjs desktop/Openfy.Windows/Assets/Social` before a direct .NET build and `node scripts/build-social.mjs ios/build/social` before XcodeGen. Android uses `:app:buildSocial`. The public HTTPS origin is `OPENFY_SOCIAL_ORIGIN` for native bundles and `NUXT_PUBLIC_SOCIAL_ORIGIN` for Nitro. Keep provider credentials outside the repository and client bundles.

## Mandatory rules

These two apply to every change on every platform. A change that breaks either one is not finished.

1. **Same functional logic everywhere.** Web/PWA, Windows, Android, iOS and macOS must behave the same: rules, ordering, limits, states, defaults, error handling and edge cases. Before implementing or fixing something on one platform, read how the others do it and match them; if the behaviour changes, change it on every platform that has the feature, or report exactly which ones are left. Only two things may differ: how it is presented with native controls, and real platform exceptions (OS restrictions, or an integration only that OS offers). "Not ported yet" is a pending difference, not an exception. Record both kinds in `docs/general/platform-parity.md`. Put shared rules under a contract fixture (see "Contracts shared across platforms").
2. **Documentation ships with the change.** Update the affected pages in `docs/` in the same change: behaviour, architecture, commands, schema versions, supported platforms, limitations, and the page's "Plataformas" and "Estado" header. Search `docs/` for statements the change makes false, index new pages in `docs/README.md` and their category README, and update this file and `AGENTS.md` when commands, architecture or contracts change. If nothing needed updating, say so in the delivery.

## Commands

Web / server (Node `^22.22.3 || ^24.15.0 || >=26`; `scripts/setup.ps1` installs a private Node under `%LOCALAPPDATA%\Openfy\runtime` and records it in `.openfy-runtime.json`, which the PowerShell scripts use instead of the global `node`):

```powershell
npm run dev          # Nuxt dev server on 127.0.0.1 (no offline/service-worker behaviour)
npm run build        # production build into .output/
npm start            # serve .output/ via scripts/serve.mjs, loopback only, reads .env
npm run typecheck    # nuxt typecheck (vue-tsc) — there is no separate lint script
npm test             # Vitest, tests/unit/**/*.test.ts
npm run themes       # regenerate web/Android/iOS theme files from shared/themes and shared/palette
npm run build:recap  # bundle recap-player into output/recap-player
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

`scripts/measure-desktop-footprint.ps1` compares visible and hidden memory, CPU and GPU of a published `Openfy.exe` against a seed library (never the personal one).

`Openfy.exe` accepts `--data-dir`, `--state-dir` and `--port` to run against an isolated library, plus self-exiting checks that write a JSON report: `--startup-check <file>`, `--smoke-test <audio>`, `--youtube-test <videoId>`, `--listening-test <audio>`, `--visual-check <dir>`, `--visual-players <dir> --visual-fixtures <dir>` (fullscreen/mini/widget captures with the Direct3D background composited), `--recap-check <dir>`; the full list is `CheckModes` in `desktop/Openfy.Windows/App.xaml.cs`. Use those isolation flags for any native test run.

Native Android app (Android SDK Platform 37, JDK 25, and a Rust + `cargo-ndk` + NDK toolchain for song recognition; exact versions in `docs/platforms/android/android-native.md`):

```powershell
$env:JAVA_HOME='D:\Android\jbr'; $env:ANDROID_HOME='D:\SDK'
.\android\gradlew.bat -p android :app:testDebugUnitTest --tests "app.openfy.android.PaletteTest"   # omit --tests for all
.\android\gradlew.bat -p android :app:assembleDebug
.\android\gradlew.bat -p android :provider-smoke:run        # real YouTube provider check on the JVM
.\scripts\test-android.ps1 -Serial emulator-5554           # unit + lint + instrumented; installs the debug APK
.\scripts\package-android.ps1                              # signed APK + update manifest in output/android
```

Gradle generates the provider bundle, recap player, locales, branding and JNI libraries during the build.

iOS builds and tests run only on macOS, through GitHub Actions. From Windows, push a temporary `codex/...` branch and run:

```powershell
gh workflow run ios.yml --ref <branch> -f publish=false -f screenshots=false
```

The full screenshot suite takes about an hour and a half and is on by default for manual runs, so enable it only for design changes.

macOS builds and tests also run only on macOS. `dev` pushes and pull requests run the unit tests; every other job has its own input (see the [Mac guide](docs/platforms/macos/macos-native.md#compilar-y-probar)):

```powershell
gh workflow run macos.yml --ref <branch> -f estabilidad=true -f grupos=paginas
gh workflow run macos.yml --ref <branch> -f paquete=true   # universal DMG + update manifest, launched twice
```

Other packages: `cargo test --locked` in `mobile/recognition`; `npm --prefix site run dev|build|test` for the landing page, which has its own lockfile and deploys through `pages.yml`.

## Never touch the personal library

The real library lives in `%LOCALAPPDATA%\Openfy\data` (or `OPENFY_DATA_DIR`). All automated tests create temp directories and set `OPENFY_DATA_DIR` themselves; follow that pattern. A `.openfy-library.lock` allows only one server per data directory, so a running Openfy instance and a second server on the same data will conflict.

## Architecture

### Server (`server/`, Nitro `node-server` preset)

- `server/database/index.ts` opens SQLite (WAL) and applies hand-written, idempotent migrations keyed on `PRAGMA user_version` (currently 14). `schema.ts` is the Drizzle mapping only — it does not create tables. A schema bump must also update the migration test expectations and the `maxLibrarySchema`/`maxSchema` defaults in `scripts/package-desktop.ps1`, `server/utils/update-maintenance.ts`, `server/utils/desktop-bridge.ts` and `desktop/Openfy.Setup/Transaction.cs`.
- `server/middleware/private.ts` is the only access control: requests must target loopback or the exact `OPENFY_ORIGIN` host, and mutating requests are origin-checked. There is no login; exposure is delegated to Tailscale Serve, and `scripts/serve.mjs` forces `NITRO_HOST=127.0.0.1`.
- `server/plugins/library.ts` starts the background worker and the desktop bridge, and emits `libraryChanged` after mutating API calls.
- `server/utils/workers.ts` is a single-flight queue: imports first, then FLAC→AAC conversions (FFmpeg), then genre scans, then the loudness scan (EBU R128 via FFmpeg `ebur128`, `server/utils/loudness-scan.ts`), then the Mixup BPM/key scan (`mix-scan.ts`). The last two never count as busy work for updates and back off after an unexpected failure. Conversions and both scans are killed and re-queued while any client reports active playback (`POST /api/activity`). Work is event-driven via `wakeWorkers()`, not polled.
- YouTube Music goes through `youtubei.js` behind an adapter (`server/utils/youtube-*.ts`, `music-*.ts`). Player scripts are evaluated in a QuickJS sandbox (`youtube-evaluator.ts`). Audio is proxied with HTTP Range by `server/api/music/youtube/[videoId]/stream.ts` and is never written to disk or cached. Local and YouTube items share collections using ids of the form `youtube:<videoId>`.
- LAN sync with the phones (`server/utils/sync-lan.ts`, `device-sync.ts`, `server/api/sync/v1/`) covers pairing, favorites/playlists, saved albums and telemetry; see `docs/system/lan-sync.md`.
- Lyrics resolution order and caching live in `server/utils/lyrics.ts` / `lrclib.ts` / `embedded-lyrics.ts`.
- Web/PWA, Windows, iOS and Android share the nine-scene Big Picture studio. Settings and the player share `app/components/ScenesStudio.vue` and the renderer in `app/lib/scenes-gl.ts`. The shared studio and native message fixture is `tests/fixtures/scenes-studio-contract.json`, alongside the shared kinetic lyrics contract. When changing scene artwork or preset looks, regenerate `public/scenes/` with `node scripts/render-scenes.mjs` using the private Node runtime and Playwright Chromium. Run `tests/unit/scenes-palette.test.ts` and `tests/e2e/big-picture-scenes.spec.ts`. See `docs/general/big-picture.md`.
- Windows embeds the local `scenes-player/` bundle through WebView2. Keep audio, clock, queue and transport native. Before a direct .NET build, run `node scripts/build-scenes-player.mjs desktop/Openfy.Windows/Assets/ScenesPlayer` with private Node. The desktop setup, start and package scripts already build it. Check `vue-tsc -p scenes-player/tsconfig.json --noEmit`, `tests/unit/scenes-host.test.ts`, `SceneStudioTests.cs` and the 62-frame `--scenes-check` in `docs/platforms/windows/performance-and-builds.md`.
- Mobile builds use the same entry with `--mobile`. Run `node scripts/build-scenes-player.mjs ios/build/scenes-player --mobile` before XcodeGen. The iOS workflow and Android's `:app:buildScenesPlayer` already bundle it. Keep `native.mobile` in the fixture, the local-only views and the native playback clocks in sync. Check `SceneStudioTests` on iOS and `SceneStudioTest`, `SceneStudioDeviceTest` and `ScenesIconsUiTest` on Android.
- Settings and the player share Scenes, Color and Style. Group new fixed variants by `singleScene` in `SCENES_STUDIO_PRESETS`. Only a selected variant can supply layers. For dedicated compositions, add the key to `STUDIO_ARTWORK`, the card in `scenes-palette.ts`, and both rendering paths under `app/lib/scenes-studio/`. List instanced meshes in `models.ts` with solids before additive light. Do not infer these artworks from the legacy layer editor. Aurora and Nebula live in `scenes-3d/sky.ts`, Prism in `scenes-3d/crystal.ts` and Caustics in `scenes-3d/underwater.ts`. Drive particles and instanced geometry from the shared clock. Concert is the automatic default. All nine scenes and their variants support optional 3D. The lazy `app/lib/scenes-3d/stage.ts` shares the WebGL2 context and clock with `scenes-gl.ts` and drives Three.js cameras and paused GSAP timelines. Keep `tests/fixtures/scenes-studio-contract.json` and both thumbnail sets in sync using `node scripts/render-scenes.mjs`. With private Node, run `node scripts/bench-eclipse.mjs --all` for nine scenes and 22 fixed presets, or omit `--all` for repeated Eclipse measurements. Check the adapter and actual buffer sizes. Use `--software` for a separate SwiftShader run.
- Motion art (the album's looping video in the desktop Big Picture) is resolved, stored and served by the server: `server/utils/apple-motion.ts` (undocumented Apple Music web-player endpoint; any unexpected answer keeps the static cover) and `server/utils/motion-art.ts` (file cache under `motion-cache/`, no SQLite state; albums of local tracks and of songs downloaded to the PC are pinned, the rest is evicted over 1 GB). Clients only call `POST /api/motion/resolve` and play `/api/motion/<key>.mp4`; every web client, phones and the installed PWA included, requests it for the large cover of the expanded player unless the browser reports data saver or a cellular link. `OPENFY_MOTION_ART=off` stops every provider request (tests, and native check runs set it). See `docs/system/motion-art.md`.

### PWA (`app/`, `ssr: false`)

- `app/pages/[[...view]].vue` is a catch-all that renders home, library, favorites, downloads, settings and local album/artist/playlist detail from the first path segment; `search`, `most-played`, `recap/[[period]]` and `music/{artist,album}/[id]` are separate pages.
- State is in Pinia stores (`app/stores/`). Library, favorites and playlists are server-owned and cached locally; queue, position, downloads, lyrics and unsynced listening sessions are per-device in IndexedDB via Dexie (`app/lib/local.ts`, Dexie version 4). The native IndexedDB version is Dexie's multiplied by 10; the migration spec in `tests/e2e/lyrics.spec.ts` opens the old database with that number.
- `app/service-worker/sw.ts` (injectManifest) precaches the shell and serves downloaded `/api/assets/*` from the cache with Range support, but never caches implicitly while streaming: only the downloads store commits a file, after size and SHA-256 verification. Streams use `streamingAssetUrl` (`?stream=1`) and are not intercepted. Updates are coordinated in `app/service-worker/update.ts`; hidden tabs that never answer (iOS freezes them) do not block, and any tab whose controller changed without being prepared reloads itself once visible and idle. Desktop Chromium holds activation (and the `skipWaiting()` promise) after a controlled page has played local audio, until its lame-duck timeout; cause not identified, so `updates.spec.ts` covers update-while-playing on WebKit only. Never reload a page to force activation: the navigation reaches the retiring worker and is lost. Offline behaviour therefore only exists in a production build.
- Appearance is a style (`classic`, `glass`, `clay`, `minimal`; `material` on Android only) plus a color, stored per device. Tokens come from `shared/themes/*.json` and `shared/palette/presets.json`; `app/assets/themes.css`, `ThemesGenerated.kt` and `ThemesGenerated.swift` are generated, so edit the JSON and run `npm run themes`. Native `Appearance.Apply` must stay idempotent. Preserve the independent motion preference and compatibility with old session files. See `docs/general/themes.md` and `docs/general/guia-nuevos-temas.md`.

### Native Windows app (`desktop/Openfy.slnx`)

- `Openfy.Core`: platform-neutral contracts, HTTP client, range/fragmented-MP4 streams, listening rules, update feed, session log.
- `Openfy.Windows`: the WinUI app. Views are built in C# code (`Views/MainWindow.*.cs` partials by area, helpers in `Views/Ui.cs`), with a single `MainViewModel`; audio is NAudio/WASAPI (`Audio/`), reactive backgrounds are Direct3D 11 (`Graphics/`).
- `Openfy.Setup`: the installer/updater, which embeds the published app as a zip payload and performs a transactional replace with library backup.
- `Services/BackendHost.cs` spawns Node inside a Job Object, creates a random current-user-only named pipe, waits for the `ready` greeting, verifies the instance id over `GET /api/status`, and restarts the backend on crashes. In `--workspace` mode it uses the repo's `.output`, `.env` and `.openfy-runtime.json`; installed, it uses the bundled `backend/` and `%LOCALAPPDATA%\Openfy\configuration.env`.
- Ordinary data flows over the same HTTP API the PWA uses. The pipe (`server/utils/desktop-bridge.ts`, newline-delimited JSON) carries only what must not be on HTTP: resolving an asset to an absolute path, importing filesystem paths, artwork preparation, change subscriptions, update maintenance and shutdown. Absolute paths must not be added to HTTP responses.

### Android app (`android/`)

- Kotlin/Compose with Room, DataStore and Media3. `android/provider-js` bundles YouTube.js plus the server's adapters and runs in QuickJS-KT, so changes to `server/utils/youtube-*` or `music-*` can affect both phones. Kotlin supplies HTTP, and audio bytes never cross JavaScript.
- `playback/PlaybackService.kt` is a `MediaLibraryService` whose single session serves the phone, system controls, Bluetooth and Android Auto (`CarMediaLibrary.kt`, `CarCatalog.kt`).
- Streaming may read the download cache but never writes to it; only explicit downloads do.
- Screens are `ui/*Screen.kt` files feeding the single `LazyColumn` in `OpenfyApp.kt`. Recap and the local Scenes studio use separate WebViews. Media3 owns playback and the scene spectrum.

### Song recognition (Android and iOS)

`mobile/recognition` (SongRec-derived Rust, GPLv3, so the combined phone apps are distributed under GPLv3) fingerprints up to 12 s of foreground microphone audio in memory. Only the fingerprint goes to Shazam's undocumented endpoint, and the match is then looked up in YouTube Music. Never log fingerprints, bodies or identifiers. See `docs/system/music-recognition.md`.

### iOS app (`ios/`)

- Standalone native iPhone app (Swift/SwiftUI, iOS 17+, `app.openfy.ios`) that searches and plays YouTube Music directly on the phone, including background/lock-screen playback, without a PC; includes a local SQLite library (`LibraryDatabase` via GRDB SPM package, migrations `v1-library`…`v8-mix-grids`), favorites/playlists, unlimited M4A offline downloads, local file import (`mp3`/`m4a`/`aac`/`flac`), listening telemetry, synced/word-by-word lyrics (embedded, LRCLIB, YouTube), Colorful themes (Clásico, Glass, Clay, Minimal), Home screen, LAN pairing/sync with Windows (QR, Bonjour `_openfy._tcp` + code, manual IP, SPKI TLS pin, Keychain token), Spotify export import (`ZIPFoundation` via SPM), and Mixup (crossfade, AutoMix, smart shuffle and the «Cruce» cover-mix scene in `Mix/MixScene.swift` + `UI/MixCrossSceneView.swift` in portrait and landscape, with rotation limited to the expanded player via `App/OrientationLock.swift`). iOS includes the 10-band equalizer and loudness normalization (`Playback/AudioEffects*.swift`, `MTAudioProcessingTap`), with system Liquid Glass in Clásico and Glass from iOS 26; the local Scenes studio uses its own WKWebView with a file sandbox and the AVPlayer clock. The annual Recap uses `WKWebView` + `WKURLSchemeHandler` (`openfy-recap://app/`, `ios/Openfy/Recap/`) with the bundled `recap-player` (`ios/build/recap-player/`, built by `scripts/build-recap-player.mjs`, built in CI). Music videos (`Playback/MusicVideoPlayer.swift`, `MusicVideoSync.swift`) switch the audio to the clip's own recording and keep a muted H.264 image in sync.
- CarPlay Audio (`ios/Openfy/CarPlay/`) shares `AppServices` with the SwiftUI window. It needs Apple's CarPlay entitlement, which the distributed AltStore `.ipa` lacks; see `docs/platforms/car-audio.md`.
- Reuses `android/provider-js` unchanged: `scripts/build-ios-provider.mjs` bundles it into `ios/build/provider/`, executed in `JavaScriptCore` (`ios/Openfy/Provider/ProviderRuntime.swift`), while `__decipher` runs inside vendored QuickJS-ng v0.18.0 (`ios/third-party/quickjs-ng/`, MIT, 1 s timeout) with the same host allowlist, 16 MiB response cap and timeouts as Android. Audio streams via `AVAssetResourceLoaderDelegate` (`openfy-yt://<videoId>`, ≤ 1 MiB chunks, single URL refresh, never written to disk), and `Mix/StreamMixAnalyzer` decodes streaming head/tail ranges in memory for AutoMix and never writes to disk.
- For native iPhone tests from Windows, follow the [Appium and WebDriverAgent guide](docs/platforms/ios/iphone-appium.md). The local USB smoke test checks the installed build, foreground state and accessible buttons. Validate playback separately and keep the Xcode checks in GitHub Actions.
- The Xcode project is generated from `ios/project.yml` with XcodeGen (`.xcodeproj` is not committed) and built/tested only on macOS in `.github/workflows/ios.yml` (`ios/OpenfyTests`). The workflow also runs the "Capturas iOS" job (`macos-26`, Xcode 26.6) using `ios/OpenfyUITests` (`-openfyScreenshots YES`, in-memory library) to verify iOS 26 simulator screenshots. On Windows, verify the bundling and AltStore Source scripts with `npx vitest run tests/unit/altstore-source.test.ts tests/unit/ios-provider-bundle.test.ts`.
- Distributed as an ad-hoc-signed `.ipa` (no certificate; AltServer needs the entitlements blob) through an AltStore Source at `https://luisrivera-end.github.io/openfy/source.json` (`ios/scripts/source-entry.mjs`, `site/scripts/build-altstore-source.mjs`, compatible with AltStore Classic, SideStore and LiveContainer). After creating a release, publish the `.ipa` with `gh workflow run ios.yml --ref dev -f tag=<tag> -f publish=true`. See `docs/platforms/ios/ios-native.md`.

### macOS app (`macos/`)

- `macos/project.yml` (XcodeGen) compiles `ios/Openfy` minus the phone-only files plus `macos/Openfy`. Product and module are both named `Openfy`, so `ios/OpenfyTests` also runs against the Mac app. Change shared files only inside `#if os(macOS)` or through `ios/Openfy/Platform/`, and run `ios.yml` and `macos.yml` after touching `ios/Openfy`.
- Shell, pages, player, Big Picture, menus, menu bar, mini player and Discord live in `macos/Openfy/`. Closing the main window keeps the music playing.
- `macos/Openfy/Link/` is the LAN server (SwiftNIO + TLS). It answers `sync/v1` exactly like Node, so Android sees a PC, and adds `link/v1` for the iPhone: pairing, control, handoff and files. Shared rules are in `ios/Openfy/Link/Core/`. See `docs/system/openfy-link.md`.
- Every stored task, observer, window and player needs an explicit close. The stability groups run `leaks` on the real app; after changing a view run its group.
- Ad-hoc signed, not notarized, no sandbox. `macos/scripts/package.sh` builds the DMG and `openfy-macos-update.json`. Publishing needs a GitHub **prerelease** and the owner's approval. There is no physical Mac: never claim sound, GPU smoothness, Bluetooth, camera or Gatekeeper as tested.

### Contracts shared across platforms

Several rules are implemented once per platform and pinned by fixtures in `tests/fixtures/*-contract.json`, which Vitest, xUnit, the Android unit tests and `ios/OpenfyTests` load. **Change every implementation and the fixture together.** Unless a path says otherwise, TypeScript files are in `shared/utils/`, C# in `desktop/Openfy.Core/`, Kotlin in `android/app/src/main/java/app/openfy/android/` and Swift in `ios/Openfy/`. `—` means no pinned implementation. macOS compiles the Swift column and runs the same fixtures, so it has no column of its own.

| Rule | Fixture | TypeScript | .NET | Android | iOS |
|---|---|---|---|---|---|
| playback, queue and catalog | `desktop-contract`, `desktop-catalog-contract` | `playback.ts`, `queue.ts` | `Contracts.cs` | — | — |
| listening, 90 % play counting | `listening-contract` | `telemetry.ts` | `Listening.cs` | `playback/ListeningClock.kt` | `Library/ListeningClock.swift` |
| lyrics matching and active word | `lyrics-contract` | `lyrics.ts` | `LyricsMatching.cs`, `RenderPolicy.ActiveLyricsWord` | `lyrics/LyricsRepository.kt` | `Lyrics/LyricsMatching.swift`, `LyricsActive.swift` |
| kinetic lyrics | `kinetic-lyrics-contract` | `kinetic.ts` | `Kinetic.cs` | `lyrics/Kinetic.kt` | `UI/BigPicture/KineticLyrics.swift` |
| ambient artwork grading | `ambient-contract` | `ambient.ts` | `Ambient.cs` | `ui/AmbientArtwork.kt` | `Shared/Ambient.swift` |
| expanded-player layout | `immersive-layout-contract` | `immersive.ts` | `Immersive.cs` | — | `Shared/ImmersiveLayout.swift` |
| Colorful palette | `palette-contract` | `palette.ts` | `Palette.cs` | `ui/Palette.kt` | `Theme/Palette.swift` |
| theme preference migration | `theme-migration-contract` | `theme-colors.ts` | `ThemeColors.cs` | `ui/ThemeColors.kt` | `Theme/ThemeStore.swift` |
| album, artist and Clay tints | `album-tint-`, `artist-theme-`, `clay-tint-contract` | `album-tint.ts`, `artist-theme.ts`, `clay-tint.ts` | `AlbumTint.cs`, `ArtistTheme.cs`, `ClayTint.cs` | `ui/` same names | `UI/Detail/DetailTint.swift`, `Theme/ClayTint.swift` |
| catalog artist viewport (presentation) | `artist-viewport-contract` | `app/assets/main.css`, `artist-identity.spec.ts` | `ArtistTheme.cs`, `MainWindow.Artist.cs` | section-based | `UI/Detail/ArtistPage.swift` (visual reference) |
| artwork URLs | `artwork-contract` | `artwork.ts` | — | `ui/ArtworkUrls.kt` | `Shared/ArtworkUrls.swift` |
| equalizer and loudness | `audio-effects-contract` | `equalizer.ts`, `loudness.ts` | `Equalizer.cs`, `Loudness.cs` | `playback/` same names | `Playback/` same names |
| Mixup analysis | `mix-contract` | `mix-analysis.ts` | `MixAnalysis.cs` | `playback/MixAnalysis.kt` | `Mix/MixAnalysis.swift` |
| Mixup bar detector | `mix-grid-contract` | `server/utils/mix-grid.ts` | — | `playback/MixGrid.kt` | `Mix/MixGrid.swift` |
| «Cruce» cover scene | `mix-scene-contract`, `mix-describe-contract` | `mix-scene.ts` | `MixScene.cs` | `ui/MixScene.kt` | `Mix/MixScene.swift` |
| music-video sync and scroll | `music-video-contract`, `video-scroll-contract` | `music-video.ts`, `video-scroll.ts` | `MusicVideo.cs`, `VideoScroll.cs` | `playback/MusicVideoSync.kt`, `VideoScroll.kt` | `Playback/MusicVideoSync.swift` |
| LAN sync | `lan-sync-contract` | `lan-sync.ts` | `LanSync.cs` | `sync/PairingPayload.kt` | `Sync/PairingPayload.swift` |
| Openfy Link (messages, pairing number, clocks, handoff) | `openfy-link-contract` | `server/utils/device-sync.ts` (clocks) | `SyncStampTests.cs` (clocks) | — | `Link/Core/` |
| saved albums (whole albums in the library) | `saved-albums-contract` | `saved-albums.ts` | `SavedAlbums.cs` | `data/SavedAlbums.kt` | `Library/SavedAlbums.swift` |
| Recap rules | `recap-contract`, `recap-scenarios-contract` | `recap.ts` | `Recap.cs` | `recap/Recap.kt` | `Recap/Recap.swift` |
| Recap player bridge (`RECAP_BRIDGE_PROTOCOL = 1`) | `recap-bridge-contract` | `recap-player/src/bridge/protocol.ts` | `RecapBridge.cs` | `recap/RecapBridge.kt` | `Recap/RecapBridge.swift` |
| contact email (bug report and suggestion) | `contact-report-contract` | `contact-report.ts` | `ContactReport.cs` | `ui/ContactReport.kt` | `Shared/ContactReport.swift` |
| search suggestions | `search-suggestions-contract` | `search-suggestions.ts` | `SearchSuggestions.cs` | `ui/SearchSuggestions.kt` | `Search/SearchSuggestions.swift` |
| recent searches | `recent-searches-contract` | `recent-searches.ts` | `RecentSearches.cs` | `ui/RecentSearches.kt` | `Search/RecentSearches.swift` |
| recovery after a playback failure | `queue-recovery-contract` | `queue-recovery.ts` | `QueueRecovery.cs` | `playback/QueueRecovery.kt` | `Playback/QueueRecovery.swift` |
| doubled song length (Apple media stack) | `song-length-contract` | `song-length.ts` | — | — | `Library/SongLength.swift` |
| failure alerts (reason, text key, action, duration) | `alerts-contract` | `alerts.ts` | `Alerts.cs` | `ui/Alerts.kt` | `Shared/Alerts.swift` |
| keyboard shortcuts | `shortcuts-contract` | `shortcuts.ts` | `Shortcuts.cs` | — | macOS only: `macos/Openfy/Desktop/ShortcutRouter.swift` |
| profile photo and banner crop | `social-crop-contract` | `social/client/crop.ts` | `SocialCrop.cs` | `social/FriendsMedia.kt` | `Social/FriendsMedia.swift` |
| font names | `font-name-contract` | `font-name.ts` | `FontNameReader.cs` | `ui/FontNameReader.kt` | — |
| Spotify export | `spotify-export-contract` | `server/utils/spotify-export.ts` | — | `spotify/SpotifyExport.kt` | `Spotify/SpotifyExport.swift` (not pinned) |
| update channels | `update-channel-contract` | `update-channel.ts` | `UpdateChannel.cs` | `updates/UpdateChannel.kt` | `Updates/UpdateChannel.swift` |
| release notes selection | `release-notes-contract` | `release-notes.ts` | `ReleaseNotes.cs` | `ui/ReleaseNotes.kt` | `App/ReleaseNotes.swift` |

- The ambient shaders are twins too: GLSL in `app/lib/ambient-gl.ts` and HLSL in `desktop/Openfy.Windows/Graphics/ReactiveSurface.cs`.
- `mix-scene-contract.json` is generated by xUnit with `OPENFY_WRITE_MIX_SCENE_FIXTURE=1`, and the kinetic one by `scripts/create-kinetic-contract.mts`.
- The desktop pipe protocol version is `DESKTOP_PROTOCOL` in `shared/types/desktop.ts` and `Contracts.Protocol`.

### Versioning and packaging

Keep `package.json` version numeric. Only `openfyChannel: "beta"` enables previews, otherwise the channel is stable. Match the GitHub prerelease flag and increase the build for the final. Only macOS uses beta. The other platforms use stable even with the display-only `openfyStage: "pre-release"`. Publish both stages as normal releases. Keep one stable AltStore source. See [release channels](docs/system/release-channels.md).

`package.json` `version` is the single source: `nuxt.config.ts` exposes it with `OPENFY_BUILD`, and `Directory.Build.props` parses it for the .NET assemblies. `package-desktop.ps1` gives each build a unique number and temporary directories: native publish/staging under `%TEMP%\Openfy\builds`, web output on the workspace volume under `output/web-build-*`. It runs the published exe's startup check from another working directory, publishes the installer and manifest to the local feed (`%LOCALAPPDATA%\Openfy\updates\feed`), and normally updates the existing installation. After verification it retains the current installer and small reports in `output/desktop`, retires obsolete packages, and removes its temporary directories. `-FeedRoot` targets an isolated feed; pair it with `-NoInstall` for QA. See `docs/platforms/windows/performance-and-builds.md`. Do not delete another active build's outputs or identify the process that removed a shared `.output` without evidence.

Every version bump needs its "Novedades" entry in `shared/release-notes.json` (Spanish text, newest first; see `docs/general/release-notes.md`). The PWA bundles it and `Openfy.Core` embeds it; the phones bundle it too; each client shows, once, every entry newer than the version it last saw (`openfy-release-seen` in `localStorage`, `release-notes.json` in the desktop state directory). The selection rule (`shared/utils/release-notes.ts` ↔ `Openfy.Core/ReleaseNotes.cs`) is pinned by `tests/fixtures/release-notes-contract.json`. Vitest and `package-desktop.ps1` refuse a version without an entry.

### Branches and pull requests

The GitHub repository (`LuisRivera-end/openfy`, public) uses two long-lived branches, enforced by repository rulesets (`gh api repos/LuisRivera-end/openfy/rulesets`):

- `dev` is the default branch and where all work lands. Pull requests always target `dev`. The repository admin may push to it directly; everyone else goes through a pull request. Deleting it and force-pushing are blocked.
- `main` only receives accepted releases, through a pull request from `dev` that the owner merges. Nobody pushes to it directly, the admin included (no bypass), and it cannot be deleted or force-pushed. The required status check `Solo dev hacia main` comes from `.github/workflows/pr-base.yml`, a `pull_request_target` workflow that never checks out PR code and closes, with a Spanish comment, any PR to `main` whose head is not this repository's `dev`.

Work locally on `dev` (tracking `origin/dev`) and never push to `main`. Publish a release with `gh pr create --base main --head dev`. Do not change the rulesets, the default branch or that workflow unless the user asks.

## Diagnostics

For failures involving requests, artwork, native↔Node communication or startup, read `docs/system/session-diagnostics.md` first. The native app writes per-session `native.jsonl` and `backend.jsonl` under `%LOCALAPPDATA%\Openfy\desktop\session-logs\`; the next real launch keeps them as `*.previous.jsonl` and the one after deletes them, so copy them if the evidence matters. Do not attribute a cause the logs do not show. Persistent Node and native error logs are separate, in `%LOCALAPPDATA%\Openfy\logs`.

Logging must never include signed stream URLs, tokens, query strings or request/response bodies, and a logging failure must never block playback.

## Conventions worth knowing

- `.ps1` files are UTF-8 with BOM and CRLF (`.editorconfig`); Windows PowerShell 5.1 misreads the Spanish strings otherwise.
- `docs/` is categorized in `docs/README.md` into `docs/platforms/` (Windows, Android, iOS, macOS, Web/PWA, Linux, Site), `docs/system/` (backend, diagnostics, streaming, downloads, lyrics, motion art, telemetry), `docs/general/` (cross-platform design direction `design.md`, `home-design.md`, themes, audits, history) and `docs/superpowers/` (dated specs and plans); `docs/platforms/windows/native-design-parity.md` tracks native parity where web CSS is the visual reference. Physical-iPhone checks listed there as pending cannot be claimed from emulated WebKit runs.
- Generated output (`output/`, `.output/`, `.nuxt/`, `**/bin`, `**/obj`) is ignored and safe to regenerate; `output/desktop` installers and the update feed are release artifacts.

## Android emulators

Before using an Android emulator, or reporting that one could not connect, follow `docs/platforms/android/android-emulators.md` (SDK at `D:\SDK`, AVDs `Openfy_API29`, `Medium_Phone_API_37.0`, `Pixel_7_Pro`; launch detached, wait for `sys.boot_completed`, step-by-step diagnosis).

## Cruce de Mixup

El umbral visual de 1 s y las fases proporcionales se comprueban en `tests/fixtures/mix-scene-contract.json`. Regenera el contrato con `OPENFY_WRITE_MIX_SCENE_FIXTURE=1` al ejecutar `MixSceneContractTests` en .NET.
