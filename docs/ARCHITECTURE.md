# CertSigner architecture

Sections 4b and 5 checked against the code on 2026-12-15 (branch `prism-2`), the rest on 2026-11-13
(commit `59dcece`). Originally from the Hermes handover
(§2, §7, §9), verified and corrected. Design tokens and UI rules are in [`DESIGN.md`](../DESIGN.md).

## 1. Build and project

- **XcodeGen** (`project.yml`); no checked-in `.xcodeproj`. CI runs `xcodegen generate`.
  - Deployment target iOS 26.0, `SWIFT_VERSION` 5.0, `MARKETING_VERSION` 1.0.
  - Bundle IDs: app `com.certsigner.app`, tests `com.certsigner.app.tests`.
- **Swift packages:** `ZIPFoundation` (from 0.9.19, IPA zip/unzip) and `krzyzanowskim/OpenSSL`
  (from 3.3.0, OpenSSL 3 xcframework).
- **Targets:**
  - `ZSign`: static library from `Vendor/zsign` + `Vendor/ZSignBridge`, `ZSIGN_IOS=1`.
  - `CertSigner`: the app. `CertSignerTests`: unit tests from `Tests/`.
- **Schemes:** `CertSigner` (explicit, so adding tests didn't change the IPA build) and
  `SigningTests` (runs `CertSignerTests`).
- **Info.plist** (generated at `Support/Info.plist` from `project.yml` `info.properties`):
  `LSSupportsOpeningDocumentsInPlace: false`; document types and imported UTIs for ipa, p12 and
  mobileprovision; URL scheme **`certsigner`** (web certificate hand-off); alternate icons
  (asset sets `AppIcon`, `AppIcon-Sunset`, `AppIcon-Mint`, `AppIcon-Midnight`, plus `IconPreview-*`).

## 2. Source tree (`Sources/`)

### App
- `CertSignerApp.swift`: creates and injects the stores: `CertificateStore`, `LibraryStore`,
  `SignedAppsStore`, `SigningQueue`, `ServerCertificateStore`, `ToastCenter`, `TabRouter`,
  `ImportCoordinator`, `RepositoryStore`.
- `RootView.swift`: owns `ThemeStore` and puts the accent into the environment (`\.prismAccent`);
  applies the stored appearance (`AppearanceAnchor`, `AppearanceSwitch`); `.onOpenURL` for file URLs
  and `certsigner://import` (`importFromWeb`); the first-launch signature toast; root sheets
  (certificate import, review, install, update); the tab shell, one native `TabView`. `\.tabVisible`
  tells a tab whether it is the one on screen.

### Components (design system)
What each file holds, and the rules, are in [`DESIGN.md`](../DESIGN.md). In short:
- Tokens `DesignTokens.swift`; accents `Accent.swift`; settings keys `Theme.swift`; `ThemeStore.swift`
  (`ThemeStore`, `RGBA` + WCAG helpers, `AppearanceSwitch`, `PowerMonitor`).
- Screens `DesignSystem.swift`; rows `PrismRows.swift`; buttons `PrimaryButton.swift`; progress
  `ProgressRing.swift`; checks and errors `Components.swift`; toasts `ToastView.swift`; `SheetDepth.swift`
  (is a sheet covering the page).
- `Prism/`: `PrismOptics.metal` (`prismCertificate`: slab, crystal and numerals; `prismInstrument`: a signing
  run), `LineFigure` (numerals made of lines), `PrismCertificateCard`, `PrismCertificateParts`,
  `PrismMaterials` (ground, toggle); `CertificateStack` (Home and Certificates), `CertificateStage` (opening
  one in place).
- Motion: `MotionLab/Core` and `MotionLab/UI` are compiled into the app; `MotionLab/Playground` is not.

### Models
`Certificate`, `InstallMethod` (also `InstallManifest`, palera URL builder,
`checkManifestService`, itms URL), `LibraryApp`, `ProvisioningProfile` + `ProfileParser`
(use `ProfileParser.parse(data:)`), `Repository`, `SigningOptions` (incl. `SigningMode`),
`SigningStep`.

### Services
- Certificates: `CertificateStore` — pairs in `Documents/Certificates/<uuid>/` as
  `certificate.p12` + `embedded.mobileprovision` with `index.json`; password in the Keychain under
  `p12-<uuid>`; `importCertificate`, `existing(p12Data:profileData:)`, `setActive`, `delete(id)`.
  Also `P12Inspector`, `DERCertificateParser`, `Keychain`.
- Signing: `SigningPipeline`, `AppBundlePatcher`, `ZSignService`, `SigningQueue`,
  `SigningValidator` (takes `mode:`), `IPAInspector`.
- Library and storage: `LibraryStore` (imported IPAs), `SignedAppsStore` (delete with Undo and
  pending-delete finalisation), `StorageService`, `CacheService`.
- Install: `InstallSession`, `LocalHTTPServer` (`NWListener`, HTTP/HTTPS, Range), `InstalledApps`
  (private LaunchServices, guarded), `ServerCertificateStore` (backloop.dev + custom certificates).
- Sources: `SourceAddress` (what is an address, when two are the same, what may be shown or logged),
  `SourceFetcher` (one request: HTTPS redirects only, 5 at most, 20 MB, 20 s), `SourceImport` (checking
  many at once: 6 at a time, 100 a round; entries keep their id, what each is follows from facts, so the
  order of the answers doesn't matter; the first address for a source wins; one write saves them all).
  `RepositoryStore` (store-owned refresh tasks, ETag / Last-Modified, icon disk cache,
  `reason(for:)`, `technicalDetail(for:)`), `FileDownloader` (up to 8 parallel byte-range
  connections for files ≥ 8 MB).
  - `RepositoryParser` reads both layouts (a `versions` array per app, or one app entry per
    version as AppTesters does) and `merge`s them: **one `RepoApp` per bundle ID** (name when there
    is none) with every version, exact duplicates (same version + download URL) removed, sorted
    newest first by `VersionOrder` (numeric components, pre-releases before the release, dates
    break ties). `RepoApp.id` is the bundle ID. Saved sources are merged again on load. Each
    refresh logs "raw entries → apps, versions (duplicates removed)".
  - Downloads are tracked per version; a version without a link, with an http link, or that
    answered 404 / 410 has its GET disabled with the reason (`unavailableReason`).
  - `SourceSearch`: per-list search with a 250 ms debounce, filtering and sorting off the main
    thread, never repeating an entry (one row per app per source).
- Web hand-off: `WebImport` (parses `certsigner://import#…`), `LaunchSignature` ("Signed with X,
  expires Y" from the app's own embedded profile, once per signature).
- Other: `ImportCoordinator`, `AppLog`, `Haptics`. `Extensions/Formatting.swift`.

### Views
`Home/HomeView`; `Library/` (`LibraryView` + `LibraryFilterSheet`, `SignAppSheet`,
`SignedAppDetailView`, `SigningProgressView`); `Certificates/` (`CertificatesView`,
`CertificateDetailView`, `CertificatePickerSheet`, `ImportCertificateView`, `ProfileRawDataView`);
`Sources/` (`SourcesView`, `SourceAppDetailView`); `Settings/` (`SettingsView` incl.
`AccentPicker`, `CustomBlendSheet`, `AppIconPicker`; `InstallSettingsView`, `StorageDashboard`);
`Install/InstallSheet`; `Search/SearchView`.

### On-disk layout (app Documents)
`Certificates/`, `Library/` (staged imports), `Signed/`, `Signing/queue.json`,
`Sources/sources.json`, `Server/`, `Logs/`.

## 3. Signing flow (app)

1. Import creates a `LibraryApp`.
2. `SignAppSheet` builds `SigningOptions`, including the `SigningMode`.
3. `SigningValidator(mode:)` runs the pre-sign checks.
4. `SigningQueue` creates a persistent job; `SigningPipeline` runs it:
   unzip → `AppBundlePatcher` (name, version, bundle ID in Strict only, optional extension removal)
   → `ZSignService` → `ZSignBridge` → `zsign_sign_folder(app, p12, password, profile,
   entitlements=NULL)` (certificate from the p12, entitlements from the profile, nested
   frameworks / dylibs / extensions signed before the main binary) → zip.
   Every start shows `SigningLogSheet` at once: `TabRouter.follow` from Home, Library and an app's page;
   inside the same sheet from Review and sign, Quick Sign and Sources.
5. Result goes to `SignedAppsStore`; the per-job log is saved and shareable ("Share signing log").

**Modes:** `.compatibility` (default) passes no bundle-ID override, keeps and signs every appex,
framework and dylib, and skips App-ID mismatch checks. `.strict` rewrites the bundle ID and blocks
on mismatch (the original behaviour).

## 4. Install flow (`InstallSession`, rewritten 2026-11-09)

- One app-wide session (`InstallSession.shared`). Re-showing the sheet never restarts the server;
  `begin()` runs in an unstructured `Task` so dismissing the sheet can't cancel it.
- Every `start` is fresh: stops the previous server, increments `generation` (stale server events
  ignored), new random port 4000–8000 (never the previous one), new UUID path token
  (`/<token>/manifest.plist`, `/<token>/app.ipa`, `/<token>/icon.png`), cancels all timers.
- Phases: `idle → preparing → waitingForPrompt → manifestSent → (stalled(.noManifest | .noPayload))
  → downloading(p) → installing → installed`, or `failed(msg)`. Phases advance **only on server
  events** (manifest request, IPA GET, bytes sent, payload complete). Lifecycle notifications are
  only logged.
- Timers (`InstallSession.swift` ~line 99): 15 s without a manifest request (Fully Local) →
  `stalled(.noManifest)`; 30 s without an IPA request → `stalled(.noPayload)`; 180 s overall →
  failed; transfer stalled 30 s → failed. While stalled the sheet offers **Reopen Prompt** and
  **Try Again**.
- After the transfer: polls `InstalledApps.info(bundleID)` every second, up to 120 times, to reach
  `.installed`.
- "Already installed" hint compares the installed app's `teamID` with the signing team ("will update
  in place" / "different team, delete first").
- Each request is logged (`LocalHTTPServer.Event.served`: method, short path with token hidden,
  status, bytes, time); "Share Install Log".

**Methods:**
- **Fully Local:** HTTPS on loopback with a trusted certificate for a hostname resolving to
  127.0.0.1 — backloop.dev's published certificate (`https://backloop.dev/pack.json`) or the user's
  own domain + certificate. Manifest and IPA both local.
- **Semi-Local:** manifest from `https://api.palera.in/genPlist` pointing at
  `http://127.0.0.1:<port>/…`; IPA over local HTTP. Checks the service first
  (`InstallManifest.checkManifestService()`); if down and `SettingsKeys.installPaleraFallback`
  (default on) → Fully Local.
- **Automatic:** prefers Fully Local when a valid certificate exists; re-checks backloop.dev at
  most every 12 h.

## 4b. In-app updates (`UpdateService`, `UpdateSheet`)

- **Release side:** `build.yml` stamps `CFBundleVersion` = the Build IPA run number
  (`CURRENT_PROJECT_VERSION`) and publishes `update.json` next to `CertSigner.ipa` on a new
  release per build (tag `build-<run_number>`, marked Latest) (`.github/scripts/make-update-json.py`): `schema`, `build`, `version`, `commit`,
  `bundleID`, `minimumOS`, `ipa {name, size, sha256}`, `published`, `notes` (commits since the
  previous release, or `.github/release-notes.md` when present). The step fails if the IPA's build
  number isn't the run number.
- **Check:** `GET api.github.com/repos/risinginvader2007-hub/CertSigner/releases/latest` (repository
  fixed in code, ETag + cached answer in `Caches/Updates`), when the app opens or returns, at most once a
  minute (setting "Check for updates automatically", default on) or from Settings → About → Updates. A release
  without `update.json` (before the updater) offers nothing.
- **Rules (`UpdateRules`):** published, not prerelease; schema 1; bundle ID `com.certsigner.app`;
  asset `CertSigner.ipa` whose size matches `update.json`; download URL is this repository's
  `github.com/…/releases/download/` over HTTPS; build newer than the installed one; minimum iOS met.
- **Run:** download (`FileDownloader`) → verify (size, SHA-256, `IPAInspector`: bundle ID and build)
  → sign with `SigningWorker` in Compatibility mode (the
  IPA's own bundle ID), or in Strict mode with the installed copy's bundle ID when that differs, so
  iOS replaces the installed app → `InstallSession.start` (same methods, prompt and stall handling as any app). Files only in
  `Caches/Updates/<build>/`; a verified download and a signed copy are reused on Try Again.
- **Certificate:** `UpdateCertificateMatcher` picks a stored certificate from the **same team** as
  the installed copy's `embedded.mobileprovision` (another team: iOS refuses the update and the
  Keychain items belong to the old team), preferring the one that signed this copy. Checks: team,
  certificate and profile expiry, .p12 in profile, App ID allows the bundle ID, password saved,
  UDID (when entered).
- **Finish:** iOS closes CertSigner while installing. `updates.pendingBuild` is saved before the
  install; on the next launch, if the running build is ≥ it, "Updated to build N" is shown and
  `Caches/Updates` is deleted.
- **An install iOS never finishes:** still running two minutes after iOS took the whole app means it
  wasn't replaced. The run ends as failed, the pending build is forgotten and Try Again works.
- **Limits:** the user confirms the iOS prompt (no silent install, no private APIs); builds before
  the updater report build 1 and must be updated once by hand; no in-app rollback (the updater only offers a higher build); earlier releases
  are kept, so a previous build can be reinstalled from its release.

## 5. Theme, light and covers

- `ThemeStore` publishes the accent once, inside one animation; nothing publishes per frame.
- `AppearanceSwitch`: System / Light / Dark sets `overrideUserInterfaceStyle` on every window at once. The
  colours of each page and sheet go over in one SwiftUI animation (`relit`, 0.30 s), only while a choice made in
  the app is taking effect; the system's bars dissolve by themselves. Nothing is laid over the window and the
  latest choice carries on from the colours on screen. `AppearanceAnchor` sets a new window's style
  before its first frame.
- `PrismLight` holds where the light stands for one certificate. `TiltSource` owns the app's only
  `CMMotionManager` and feeds every live certificate: 120 Hz while the phone moves, 15 Hz once the
  phone and all lights have been still for 1.5 s, off when none is live (`PrismLiveliness`).
- `PrismOptics` is drawn only when its picture changes: the lit share is rounded to the states its
  52 marks can show (on the instrument 60, with twelve steps from one to the next), and the view is compared before drawing. Each redraw emits the "Optics redraw"
  signpost.
- `LibraryTimeline` works out groups, scale and places once for its apps; a finger only picks from them.
- Pictures from sources (`RemoteImageCache`): at most 12 MB, counted as the bytes arrive; rows
  that want the same picture share one request, which stops when the last of them is gone.

## 6. Web installer ("Get CertSigner")

Live at https://risinginvader2007-hub.github.io/CertSigner/. User-facing description and setup are
in the README.

- **WASM signer:** `web/wasm/build.sh` builds OpenSSL 3.3.2 (sha256-pinned, `no-module`) with
  `Vendor/zsign/*.cpp` and `web/wasm/zsign_web.cpp` using Emscripten 3.1.74 → `web/site/wasm/
  zsign.{js,wasm}` (ES module, factory `createZsign`; gitignored, built in CI).
  - `zsign_web_sign(app, p12, pw, profile, bundleId)` → 0 / -1 (assets) / -2 (signing).
  - `zsign_web_inspect(p12, pw)` → JSON `{ok,name,notAfter,sha1}` or error `password` /
    `format` / `empty`.
- **`web/site/js/signer-core.js`** (shared by page, Worker and tests): XML + binary plist parsers,
  `parseProfile`, `validate` (p12 password, cert/profile expiry, cert SHA-1 in the profile's
  `DeveloperCertificates`, device-limited and revocation notes), `targetBundleID` (`*` keeps the ID;
  `TEAM.prefix.*` keeps it if it fits, else `prefix+certsigner`; explicit App ID uses it),
  `readIPAInfo`, `inspectP12`, `signIPA` (in memory, MEMFS + fflate 0.8.2 vendored in
  `web/site/js/vendor/`).
- **Page:** `index.html`, `style.css`, `js/app.js`; signing in `js/sign-worker.js` (module Web
  Worker). Strict CSP: `default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; connect-src
  'self' <relay>; style-src 'self'` — no inline styles or scripts. `web/scripts/prepare-site.mjs`
  fills `__RELAY_URL__` / `__RELAY_ORIGIN__` and writes `web/dist` + `app/build.json`; the unsigned
  IPA is copied same-origin to `app/CertSigner.ipa`.
- **Flow:** pick files → check and sign → upload only the signed IPA → **Install**
  (`itms-services://…`) → **Import Certificate into CertSigner** →
  `certsigner://import#<base64url JSON {v:1,name,p12,profile,password}>`. The app's
  `RootView.importFromWeb` parses it (`WebImport`), skips duplicates, imports and sets it active.
  The page keeps the certificate (`state.handoff`) in memory only until import, Start Over or
  `pagehide`; the Import button shows only on iOS. Requires an installed app at build 87 or later.
- **Relay** (`worker/src/index.js`, Cloudflare Worker `get-certsigner`, KV binding `STORE`, rate
  limiter `UPLOAD_LIMITER` 5 uploads / 60 s / IP):
  - `POST /upload`: origin must be in `ALLOWED_ORIGIN`; ≤ 25 MB (`MAX_BYTES`, KV value limit);
    ZIP with `Payload/*.app/Info.plist`; returns a 256-bit hex id.
  - `GET /i/<id>/manifest.plist` (metadata from the IPA), `GET /i/<id>/app.ipa` (Range).
  - Expiry: KV TTL 600 s; re-put with 120 s TTL after the first complete download; every read also
    checks the age.

## 7. CI (`.github/workflows/`)

- **`build.yml` ("Build IPA")** — push to `main`, or `workflow_dispatch` (input `web_only`):
  - `build` (macos-latest): xcodegen → unsigned Release `xcodebuild -sdk iphoneos` → zip `Payload/`
    → `CertSigner.ipa`. On `main` it creates release `build-<run_number>` ("CertSigner (build
    <run_number>)", marked Latest); earlier releases are kept for rollback.
  - `web` (ubuntu): IPA (from this build, or from the latest release when web-only) → WASM build
    (OpenSSL cached) → Playwright → fixtures → `node --test tests/*.test.mjs`. Artifacts
    `web-site`, `web-test-screenshots`.
  - `relay` (main only): `bash worker/deploy.sh`; no-op without `CLOUDFLARE_API_TOKEN`.
  - `pages` (main only): `prepare-site.mjs` with the relay job's URL or `vars.RELAY_URL`, then
    deploy-pages.
- **`signing-test.yml` ("Signing test")** — push to `main` / `ui-overhaul`, or dispatch:
  `.github/scripts/make-signing-fixtures.sh` (2-extension IPA, framework, dylib, CA-issued p12 with
  password `test`, explicit mismatching profile `ABCDE12345.com.other.app` vs app `com.husk.test`)
  → `xcodebuild test -scheme SigningTests` on a simulator with `TEST_RUNNER_CS_FIXTURES` → checks
  the signed IPA's PlugIns. The log is `tee`d and every result grepped.
  Everything runs as three jobs at once (`tests`, `screens`, `taps`), each with its own artifacts
  (`test-logs-<part>`, `prism-screenshots-<part>`); chosen tests (`-f only=`) share one job (`chosen`).
- **Tap tests (`UITests/`, target `CertSignerUITests`):** the real app on made-up data
  (`Sources/App/DemoWorld.swift`, debug only): the certificate, the stack, every way of signing. Filmed
  (`RECORD=1` in `run-tests.sh`). `-f only="CertSignerUITests/<test>"` runs one.
- **Test suites (`Tests/`):** SigningPipeline, ThemeStore, Accent, AppearanceCrossfade,
  DeleteFlow, SourcesRefresh (network: apps.sidestore.io), StorageService, InstallServer,
  AppIconStore, Performance, LaunchSignature, WebImport. Web: `sign`, `worker`, `e2e` (Chromium +
  WebKit; asserts no request contains the p12, password or key).

## 8. Infrastructure and external services

- **GitHub:** public repo `risinginvader2007-hub/CertSigner`; Releases (one per build, `build-N`; build 115 and earlier use the old `latest` tag), Pages (source:
  GitHub Actions), Actions. Repository **variable** `RELAY_URL =
  https://get-certsigner.risinginvader2007.workers.dev`. No repository secrets.
- **Cloudflare:** Worker `get-certsigner` on the `risinginvader2007` workers.dev subdomain, KV
  namespace `get-certsigner-store` (id `b99216883f054524a52bbb3527f44045`). Deployed by hand from
  the owner's PC with `wrangler login` (OAuth; token stored only on that PC). CI cannot redeploy it
  until the owner adds `CLOUDFLARE_API_TOKEN` (and possibly `CLOUDFLARE_ACCOUNT_ID`) as secrets.
  - Manual redeploy (OAuth): `cd worker && npx wrangler login`, copy `wrangler.toml` to
    `wrangler.deploy.toml`, set the KV id in it, `CI=1 npx wrangler deploy --config
    wrangler.deploy.toml`, delete the copy. With a token: `bash worker/deploy.sh`.
- **Third parties:** `api.palera.in` (Semi-Local manifests), backloop.dev (public 127.0.0.1
  hostname + certificate, run by a third party, can lapse), ZIPFoundation, OpenSSL.
- **Private Apple APIs (all guarded with `responds(to:)`):** `_setAlternateIconName:
  completionHandler:`, `LSApplicationProxy`, `LSApplicationWorkspace`.
- **Vendored:** zsign (MIT, commit `9299685bab7ef99827e06e5dfda93af747386590`, patches in
  `Vendor/README.md`), fflate 0.8.2 (MIT).
- **Web toolchain:** Emscripten 3.1.74 (`mymindstorm/setup-emsdk@v14`), OpenSSL 3.3.2 source,
  Node 22, Playwright 1.65.0 (CI, `--no-save`), Wrangler 4.

## 9. Diagnostics without a Mac

Push a throwaway `diag/<name>` branch with a `diag-screens.yml` workflow that builds for the
simulator (largest iOS 26 Pro Max), launches with env hooks (`SIMCTL_CHILD_CS_TAB`, `CS_SHEET`,
`CS_SCROLL`) and takes `simctl io screenshot`; download the artifact, then delete the branch. The
hooks were diag-only and are **not** on `main` (they would have to be re-added on the diag branch).
Earlier diag branches (`diag/screens*`, `diag/profile`) were deleted, never merged.
