# Technical decisions and pitfalls

Why things are the way they are, what was tried and rejected, and mistakes not to repeat.
Originally from the Hermes handover (§5, §6), 2026-11-07 → 11-10. Add new entries with a date.

## Decisions

### Signing
- **Compatibility is the default signing mode** (build 45). It passes no bundle-ID override to
  zsign, keeps and signs every appex, framework and dylib, and skips App-ID mismatch checks. Verified
  on device by the owner: Husk (`com.husk.app`, two extensions) installs and works this way,
  matching FlareStore. **Strict** keeps the original behaviour (rewrite bundle ID, block on mismatch).
- **Entitlements come from the profile, unchanged, for every executable** (zsign without an
  entitlements file; `archo.cpp` uses one blob for the app and each appex). With an explicit
  profile for another App ID, every signed app and extension gets that App ID as
  `application-identifier` and the profile's App Groups / keychain groups — it shares that app's
  identity (Keychain, App Groups, system UI such as the Dynamic Island's Now Playing tap, which
  opened CertSigner because the web installer gives CertSigner the profile's App ID as its bundle
  ID). Build 103: Compatibility shows a **non-blocking** warning for this; Strict refuses
  CertSigner's own bundle ID (app and pipeline) and `suggestedBundleID` no longer proposes it for
  other apps; the signing log reads each bundle's real entitlements back from its signature.
  Deferred until the owner has a wildcard or matching profile: per-bundle entitlements
  (`TEAMID.<bundle ID>`, app's own groups filtered by the profile) — a single explicit profile can't
  give other apps a valid identity of their own, so it would not help with explicit-only profiles.
- **Conclusion (2026-11-14):** Dynamic Island/Now Playing opening CertSigner is caused by sideloaded
  apps sharing the profile's explicit App ID; fix needs a second profile with a different App ID or
  a wildcard; not a CertSigner code bug. (The owner's FlareStore dev and dist profiles both use
  `A2V52T4RD8.app.serval455.apricot580`; the per-bundle entitlements fix is dropped for now.)
- The app reads the App ID from `Entitlements["application-identifier"]`, never `Name` /
  `AppIDName` (confirmed with the "Raw Profile Data" screen, build 42).

### Install
- **Install phases are driven by server events** (manifest request, IPA GET, bytes, completion).
  Lifecycle-driven phases caused permanent waits — the CapCut "stuck at Confirm" bug.
- **One app-wide `InstallSession`**; every start gets a fresh port and path token, and stale
  server events are dropped by `generation`.
- **LaunchServices private classes for "is installed"** — guarded with `responds(to:)`, treated as
  optional.
- **Semi-Local falls back to Fully Local** when `api.palera.in` is down (setting, default on).

### Sources
- **Refreshes are owned by `RepositoryStore`**, not view `.task`: view re-renders kept cancelling
  them and showing "cancelled". `CancellationError` / `URLError.cancelled` are never shown as
  errors. 20 s timeout, one retry after 1.5 s, ETag / Last-Modified, Retry button (build 53).
- **Parallel downloads only for files ≥ 8 MB** (up to 8 byte-range connections).
- History: on 2026-11-08 the owner briefly dropped Sources / URL downloads; they were re-added the
  same day (build 17) and are a shipped feature.

### UI
- **Two shapes only:** actions are 52 pt `AppButtonStyle` capsules; navigation / info are rows in
  one clipped card. Buttons in Lists go *under* the card with `.buttonRow()`.
- **Certificate picker is a bottom sheet, not a `Menu`:** on iOS 26 the menu snapshot blurred the
  pill and showed a square box, and long IDs wrapped mid-word. Short-label menus were kept.
  `.identifierText()` = one line, middle truncation.
- **Pills use non-interactive glass:** `.interactive()` bloom bled outside the capsule.
- **Delete animation:** one shared motion (press 0.96 → slide left + fade, no blur → spring
  collapse). The clip (`DeleteClipShape`) applies only during a delete so shadows survive at rest.
  Data is removed **before** re-render so stale cards don't flash back. Detail screens pop first,
  then animate the row.
- **Undo only for signed apps.** Certificates would need a Keychain password restore.
- **Toasts:** 2.5 s plain, 5 s with Undo (reconciled two conflicting owner requirements).
- **No rolling numbers for download sizes or progress** — the owner said they "make me dizzy".
  `numericTransition` is used only on list counts (added later in the audit).
- **App icon change uses private `_setAlternateIconName:completionHandler:`** (no alert), via the
  ObjC runtime, guarded, falling back to the public API. `AppIconStore` is optimistic and reverts on
  error. Rejected: testing by really changing the simulator icon — it hung the simulator host; the
  setter is injected in tests.
- **Icon change crash on iOS 27.2 (build 98 diagnostics, 2026-11-14):** the private call changes the
  icon, then the app dies with SIGTRAP ~2 s later. Cause: UIKit calls the completion block off the
  main thread, and the block called `AppIconStore.select`'s closure, which Swift had inferred as
  main-actor isolated (formed inside a `@MainActor` method, passed as a non-`@Sendable` parameter);
  the runtime isolation check traps. The "app closes, alert over the Home Screen, relaunch" was this
  crash, not iOS closing the app. Fix: the setter's completion is `@Sendable` (never isolated); the
  block is built in a `nonisolated static func`, captures no main-actor state, logs
  "completion fired on main=…", and hops to `DispatchQueue.main` for everything else. Rule: any
  closure handed to a system or private API callback must be `@Sendable`/nonisolated and hop to main
  itself; never `MainActor.assumeIsolated` there. **Verified on the owner's iPhone (iOS 27.2,
  2026-11-14):** the icon changes with no crash, but the **system alert still appears** — the
  private API no longer suppresses it on iOS 27.2. The owner accepts the alert; no further work.
- **Accents:** selection stored by id; old `AccentOption` raw values are the solid ids, so they
  migrate. Labels are black or white at ≥ 4.5:1; per-appearance readable tint ≥ 3:1.

### Theme and performance (2026-11-09, build 67)
- **Theme: animate one value, never publish per frame.** Before, `ThemeStore` published on every
  CADisplayLink frame (~8 publishes per change in tests). Now 1 (+1 to clear the fade).
- **Background: one Canvas at 30 fps with pause triggers.** Rejected: a view per blob at 60 fps.
  Measured in the simulator: frame 1.28 ms → 0.23 ms (dark), 0.34 → 0.23 ms (light). In dark mode
  lights are drawn straight onto the base (an extra transparency layer cost more than it saved).
- **Appearance switch uses a snapshot cross-fade** — SwiftUI can't animate `preferredColorScheme`
  without a flash.
- Card shadow on a single base shape; no shine sweep on repeated Library rows.

### Line (2026-12-19)
- **Numbers a screen is about are drawn from lines** that also measure something. The lines are read out of SF
  Pro's own outlines once and kept; the certificate's shader gets the result as a small texture. Rejected:
  drawing text over the crystal (it can't be bent with it) and a custom font (a second set of shapes to keep).
- **No share for a step nobody measures.** zsign reports lines, not how much is left, so "Signing" moves with
  each line and shows no percentage. A made-up estimate was the old behaviour.
- **A job is one file** (bundle ID, version and size), not one bundle ID. Two versions of an app can be queued,
  the same file can't twice, and a file that was picked is never swapped for a record in Library.
- **The default certificate can always sign.** Deleting it makes the first one that can the default, in the
  order they are listed, or none. An expired one can be opened but not be the default. A queued job never moves
  to another certificate by itself.
- **What was started survives a detour.** Quick Sign or Re-sign without a certificate keeps what it was about in
  `ImportCoordinator` and goes on after the import. Leaving the import forgets it.
- **A damaged index is never written over.** It is moved aside and said; stores write first and change what they
  show only when the write worked.
- **A source address is a secret until proven otherwise.** It can hold a token. Only server and path are shown,
  spoken or logged, and "the same address" compares what RFC 3986 calls equal, case kept in paths and queries.
- **Checking many sources depends on facts, not on the order of answers.** Each entry keeps the facts about it;
  what it is, and which of two is the duplicate, follows from them every time. The first address for a source
  wins, so adding waits for the addresses above it. Tested in every order. Rejected: deciding when an answer
  arrives (the second finding of the audit, A18).
- **The timeline owns its gesture in UIKit.** A drag across it selects and the page stays still; a vertical one
  scrolls the page. SwiftUI's drag took part in both.
- **The signing screen's end is shown by the instrument first**, then by words and keys, then iOS asks to
  install. The install is claimed once from the queue, so two screens can't both ask.

### Prism 2.0 (2026-12)
The theme notes above describe builds 67–118. From 2.0:
- **A container must not grow with what it is offered.** The certificate card filled any height, and the
  deck proposed the height it had just measured, so opening Certificates never finished laying out.
  The card's height now follows from its width alone and the deck is a stateless `Layout`. Guarded by
  `PrismLayoutTests`.
- **The certificate opens where it lies** (2026-12-16, replaces the zoom). The system's zoom fades the
  source out before the destination comes in. With nothing behind the card that was a black flash of
  about 0.15 s on the iPhone, opening and closing; on the simulator it had been taken for a recording
  fault. There is now one certificate on screen: it stays in place, what is around it leaves and its page
  comes in under it (`CertificateStage`). Nothing is pushed, so the way back (chevron, edge swipe,
  VoiceOver escape) is the stage's own.
  - The two contents share one place, so they are never both readable (`StageFade`).
  - Rejected: tuning the zoom's source, a copy of the card over the transition, a delay. Each hides the
    gap on one device and leaves it on another.
- **The stack moves a card in two steps**: up out of the stack, then down on top of it. Order and height
  can't change in one step without a card passing through another. Only the front card is live; the ones
  behind are the same drawing at rest.
- **Home holds three certificates.** More would push the actions off the screen; the rest are one tap away
  under "All N certificates". At accessibility text sizes it holds one, with "Switch Certificate".
- **Switching the certificate is for the next app.** A job keeps the certificate it was queued with, and
  nothing is signed again.
- **Signing opens its own screen from every place it starts.** The instrument existed but only a tap on a
  running row in Library showed it, so in daily use it was never seen. One router call (`TabRouter.follow`)
  for re-signing; Review and sign and Quick Sign turn into it inside their own sheet. The install prompt
  waits until that screen has shown the result; if it was closed before, the app asks.
- **UI tests use made-up data in the app itself** (`DemoWorld`, debug builds only, off unless the test sets
  its variables). Everything is the app's own code except the signer, which takes a known time.
  Unit tests had passed while the signing screen was unreachable; a tap through the app can't.
- **A root title takes no room in its row.** Pulled into the bar with negative padding, iOS 27 measured
  Library's first list row too tall and set the title 16 pt lower than on the other tabs.
- **ProMotion only where it shows.** `CADisableMinimumFrameDurationOnPhone` lets the app's own
  animations run above 60 Hz; the signing ring and traveller, which can run for minutes, stay at 60.
- **The dial rounds to what 60 ticks can show.** Progress animates every frame, the picture changes
  twice per tick; the rest were identical redraws. A test compares the rounded and exact pictures.
- **One motion sensor for the app**, slow while nothing moves; each light eases by elapsed time, so the
  rate can change without a visible difference. Rejected: one manager per certificate.
- **An update iOS never confirms ends after two minutes** and can be tried again. An install that iOS did
  take replaces the app, so a late success is not lost.
- **Sign an App from a certificate's page doesn't change the active certificate.** It did, silently.

### Web installer
- **An iPhone whose browser hides its iOS version is asked** (Chrome, Firefox and Edge report 18 on every
  newer iOS). Nothing is downloaded before the answer. Rejected: guessing; the wrong build fails only
  at install, after signing.
- **Signing happens in the browser.** Rejected: server-side signing (privacy requirement).
- **The relay holds only the signed IPA**, in KV. KV rather than R2 because R2 was believed to need
  a card on the free plan (not re-checked). KV's 25 MB value limit set the max upload; the original
  spec said 50 MB, knowingly lowered (a signed CertSigner is ~6 MB).
- **Certificate goes to the app via a URL fragment of a `certsigner://` link** — local only, never
  requested over the network. Rejected: uploading the certificate to the relay for the app to
  fetch (breaks the "never uploaded" guarantee).
- **Entitlements are the profile's, via zsign's default behaviour.** Explicit pruning of
  entitlements the profile doesn't allow was not separately implemented.
- **Cloudflare deploy was done from the owner's PC with `wrangler login` OAuth.** Browser automation
  was blocked by Turnstile; no API token was created, so CI can't redeploy the Worker.

- **A look is changed by animating the colours, not by dissolving the window** (2026-12-21, from recordings of build
  125 on the owner's iPhone). `UIView.transition(.transitionCrossDissolve)` on the window lays a picture of the old
  screen over the live one. The selection was still moving below it, so it was there twice, and what is drawn by
  Metal (every recess with an inner shadow, the crystal) kept the old look until the dissolve had ended, then jumped.
  Now the window has the new style at once and each page's colours go over in one SwiftUI animation (`relit`); only
  the navigation and tab bars dissolve, each by itself.
  - Rejected: `UIView.animate` around the style change (on the iOS 27 simulator three switches of four, and with
    SwiftUI's own curve all four, showed nothing between the old colours and the new), a longer dissolve, a delay
    before the thumb moves.
  - Measured on the CI simulator (it compares the two, it says nothing about an iPhone): the dissolve ran over colours
    SwiftUI was animating too and drew 3 to 5 pictures in 350 ms, the longest wait 134 to 279 ms. Now it is 8 to 13
    in most switches (5 and 8 once each), longest 48 to 147 ms, and the tap itself costs under 1 ms instead of 8 or
    more. The main thread does more in total (about 230 ms a change, before 90): it draws the way between. To be
    checked on the iPhone.
  - `AppearanceTaps` watches it on the screen's own pixels, ten times slower. It fails on the window dissolve.
- **The signing instrument is one dark object in both looks** (2026-12-21, the owner's choice). The light look had
  engraved dark marks on a pale dial. The dial, the marks and the lights are now the same; only the rim, the glass
  and the shadow around it take the room (`kInstrumentLightRoom`).
- **The instrument's `onChange` listens to the phase, never to the whole state** (2026-12-21). SwiftUI drops an
  `onChange` that fires several times in one frame ("tried to update multiple times per frame"). A small app is signed
  in a moment, its news come faster than frames, and the last one, saved, was lost: no green light, no sign. The
  measured share is now animated by `.animation(_:value:)`, which can't be dropped.
- **Progress is said once per percent of the step, not of the run** (2026-12-21). Packaging is 15% of a run, so it
  went forward in jumps of 7%. Nothing is estimated: `ProgressThrottle` passes on what was measured, more often.

## Pitfalls (don't repeat)
- **No SwiftUI drag gestures across controls inside a scrolling form** (Settings stuck-scroll
  report, 2026-11-28): `.gesture(DragGesture(minimumDistance: 0))` claims the touch before the form
  can scroll, and build 113's `.simultaneousGesture(DragGesture(minimumDistance: 10))` with a
  direction check still didn't fix it on the owner's iPhone — a SwiftUI drag recognizes first and
  can only ignore the movement afterwards. `SlidingSegmentedControl` now uses a UIKit layer
  (`SegmentGestureLayer`): a tap recognizer, and a pan recognizer whose `gestureRecognizerShouldBegin`
  declines a pan that isn't predominantly horizontal (`ScrubIntent`, 1.5×) before it begins; the
  form's scroll-view pan is required to wait for it, so a scrub doesn't also move the page. A
  cancelled scrub restores the highlight. The Line rewrite brought the fault back with a simultaneous
  SwiftUI drag; the tap tests found it (2026-12-20). Every control drawn sideways (choices, switches,
  the stop dates) now uses `SidewaysPan`, and `testAPageScrollsFromItsControls` holds it.
- **No empty tab badges on the system tab bar** (build 102 → owner saw no dot on iOS 27): `.badge(Text(""))`
  is not guaranteed to draw anything on the iOS 26+ tab bar. Use a count badge (`.badge(1)`), the same
  API as the Library count; the custom iOS 16–25 bar draws its own dot.
- **The update sheet must never be blank** (build 102 bug): it showed a faint `LoadingSkeleton` while
  a background check ran, and its own check returned at once when one was already running, so it
  could stay on that near-invisible placeholder (no Update button). Now one check runs at a time in
  its own task and a second caller awaits it; `UpdateService.sheetContent` maps every state to
  visible content (spinner + text, details, error + Try Again + Share Log, up to date).

### Swift / XcodeGen
- `ProvisioningProfile.parse` does not exist — use `ProfileParser.parse(data:)` (broke run 82).
- `AppIconStore.shared` must be initialised on the main actor (a default argument reading
  `UIApplication` caused an isolation warning).
- `ThemeStore.currentTraits` is intentionally non-private: tests must resolve colours with the same
  traits as the store.
- Known pre-existing warnings to filter from CI logs: `Services/FileDownloader.swift`, and
  `Services/LocalHTTPServer.swift` ~lines 105–110 (captured `var resumed` in a concurrent closure,
  Swift 6 warning).

### zsign
- **Under Emscripten, `mmap(MAP_SHARED)` writes never reach MEMFS**, so binaries came out unsigned.
  `msync` alone didn't help. Keep patch 4 in `Vendor/zsign/common/fs.cpp` (buffered map +
  write-back, `__EMSCRIPTEN__` only; no effect on iOS).

- **Read-only files in an IPA break on-device signing** (2026-11-13). zsign opens every binary
  for writing to insert the signature; a file without write permission (CertSigner's own
  `OpenSSL.framework/OpenSSL` is stored 0555) is skipped as "non-Mach-O" and the app fails with
  "Can't parse BundleExecute file". `SigningWorker` now gives the owner write permission on every
  unpacked file before zsign runs (`AppBundlePatcher.makeWritable`). The WebAssembly signer never
  hit this (in-memory files have no permissions), which is why the web installer worked.

### Tests
- **Signing fixtures need a CA chain.** A self-signed leaf fails in zsign; the leaf is issued by a
  test CA carried in the p12 (like Apple's WWDR). App fixture p12 password: `test`. Web fixtures
  generate a random password per run in `web/tests/fixtures/password.txt` (gitignored).
- **Timing-based tests are flaky.** ThemeStore fade sampling windows needed widening; the Sources
  refresh "still running after 50 ms" check raced a fast 304. Prefer deterministic checks
  (`ThemeFade.stops(at:)`, checking completion).
- **A test of a screen isn't a test that people reach it.** Every way to start something gets one tap test in
  `UITests/`.
- Simulator `CertificateStore()` uses the real test-host `Documents`; tests must delete what they
  create (`WebImportTests` does).
- The test source is `https://apps.sidestore.io/`. The owner's "WuXu's Library" source URL is unknown.

### GitHub Actions / web
- **A test build uses the Xcode its tests ran on** (2026-12-16). iOS decides some system behaviour by the SDK an
  app was linked with, so an IPA from Xcode 26 on iOS 27 is a mix the iOS 27 tests never saw. `build.yml` has an
  `xcode` input (26 or 27; releases stay on 26 until the owner decides). Xcode 27 exists only on the `xcode-27`
  runner; on `macos-latest` the lookup found nothing and quietly kept 26.6, so a missing version now stops the run.
- An unquoted `name: Test: …` breaks the workflow file; `workflow_dispatch` then reports "no trigger".
- Playwright 1.49 can't install deps on the current Ubuntu runner — pinned to 1.65.0.
- The `Signing test` workflow `tee`s the full log; `tail -n 60` used to hide earlier suites.
- Playwright's WebKit screenshot injects an inline style the CSP refuses: check console errors
  *before* screenshots.
- On 2026-11-09 Actions had a major outage: runs failing with "workflow file issue" and zero jobs
  were GitHub's fault — re-run them.
- GitHub Pages caches up to ~10 min; add `?v=$RANDOM` when verifying.
- New workers.dev subdomains take a few minutes to answer (000, then 200).
