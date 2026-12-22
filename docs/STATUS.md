# CertSigner status

Living document: update it whenever something is verified, shipped or found broken.
Last updated: **2026-12-22** (Line on branch `prism-2`, iOS 26 and later; not released, not merged. `main` is still build 118).

## Line (branch `prism-2`, unreleased)

| | |
|---|---|
| What it is | The whole app rebuilt natively in the approved Line design (v10.2 with corrections A17 to A19). Replaces Prism 2.0, which was never released. Needs iOS 26; iOS 27 is the main target |
| New for the user | Stop dates in Library, several sources at once, Quick Sign with the bolt, one-time certificate choice, one signing screen from every place |
| Safer than 118 | An expired certificate never becomes default, damaged lists are kept aside, source addresses never reach the log whole, answers from sources are limited, one install offer per app |
| What it isn't | Signing, entitlements, Keychain access, bundle ID and icon are unchanged from build 118 |
| Older iPhones | Build 118 stays published; the updater and the web installer never offer this below iOS 26 |
| Corrected since build 125 | The signing instrument is the same dark, lit object in Light and Dark; changing the look is one movement without a doubled choice; an app signed almost at once ends like any other; Library's header no longer lays words over each other |
| Automatic checks | All on `01400a5`: iOS 27.2 (run 50887688921, Xcode 27.3) and iOS 26.5 (run 50887763385, Xcode 26.6), each 229 unit and integration, 17 screenshot and 28 tap tests, no failures; signing in Strict and Compatibility and the updater's signing of the published build inspected on both |
| Private test build | Build 126 (Build IPA run 50887873249, `01400a5`, Xcode 27.3, app only, encrypted artifact). Not published |

One iOS 26 run (50887763385) held two blank pictures of Home in Dark that its tests didn't notice. Not seen again in five more
rounds of that test on the same app code (runs 51003604128 and 51006747792), so most likely the simulator, not proven. Since
`6e04863` a page that wasn't drawn fails the screenshot tests.

Build 125 ran on the owner's iPhone 16 Pro Max (2026-12-21); **build 126 has run on simulators only**. The checklist is in
`docs/FEATURE_INVENTORY.md`. Only a device can answer: frame pacing at 120 Hz, GPU time, heat and battery;
the tilt light; swiping back half way; haptics; an update over build 118 with real data; a real install.

## Released: snapshot of build 118

| | |
|---|---|
| Release commit | Build 118 was released from `62f15f1` (code = release candidate `eef3f90` + release notes). Build 115 came from `546cdd6` |
| Tags | `build-118` (one release per build from now on), `latest` (old rolling tag, frozen at build 115 / `546cdd6`; kept for rollback), `pre-ui-overhaul` = `41316d2` (rollback point, release build 24), `settings-scroll-test-546cdd6` (prerelease test build 114, still published) |
| Latest release | "CertSigner (build 118)" (`build-118`), published 2026-12-14; `CertSigner.ipa` (6,378,956 bytes) + `update.json` (build 118, SHA-256 matches; bundle ID, iOS 16.0 and updater rules checked). Build 115 is still published |
| CI at `eef3f90`/`62f15f1` | Signing test 49314461386 ✅ (145/145 XCTests, iOS 16.0 target, membership checks); Build IPA run 118 ✅ (build, web, relay, pages). Earlier, at `546cdd6`: | Build IPA run 115 ✅ (build, web, relay, pages); Signing test run 88 ✅ (107/107 XCTests, self-update signing required, Strict + Compatibility outputs inspected, 12/12 release-fetch script cases) |
| License | MIT (`LICENSE`, `a71664c`); README rewritten from the code (`6120445`) |
| Web installer | https://risinginvader2007-hub.github.io/CertSigner/ — HTTP 200 on 2026-11-28, serving build 115 |
| Relay | https://get-certsigner.risinginvader2007.workers.dev — HTTP 200 on 2026-11-28 |
| `api.palera.in/genPlist` | HTTP 200 on 2026-11-28 (Semi-Local available) |
| backloop.dev certificate | **Expired 2026-10-29** (still expired on 2026-11-28). Fully Local works only with the owner's own domain certificate; Automatic falls back to Semi-Local |

## Verified

- **CI (run 88 at `546cdd6`):** app builds with no new compiler warnings; 107/107 XCTests, including the
  real signing pipeline, the four self-update signing tests on the release IPA (now required, never
  skipped silently), the update-run tests (cancel/retry, verification, install hand-off failures),
  and real-loopback install-server Range tests. Web tests pass in every Build IPA run (WASM signing of
  the real IPA, relay logic, Playwright e2e in Chromium + WebKit incl. "no request contains the p12,
  password or key").
- **On the owner's iPhone:** the web page signs and installs CertSigner; earlier builds' signing,
  install (Semi-Local via palera), Sources, deletes and the UI in general; Compatibility mode with
  Husk; **in-app update build 95 → 96** (2026-11-14; builds ≤ 94 can't self-update, read-only
  `OpenSSL.framework/OpenSSL` made zsign fail, fixed in `80e5e7f`); **Sources** one row per app,
  versions newest first (checklist 21) and **light-mode glows**, Glow intensity, light/dark
  cross-fade (checklist 18–19), both 2026-11-14; **app icon change** without a crash (build 100+;
  the system alert still appears on iOS 27.2, accepted); **update indicator** with builds 109 → 110
  (Settings tab badge, Updates row dot, Home card; 2026-11-14); **Settings scrolling** when a swipe
  starts on a sliding segmented control (Signing mode, Appearance, Glow intensity, Accent type) —
  still stuck in build 113 (`68acf4a`, SwiftUI drag), fixed by the UIKit pan in `546cdd6`, confirmed
  by the owner on test prerelease build 114 (2026-11-28) and released as build 115.
- **Dynamic Island / Now Playing opening CertSigner:** explained, not a code bug — sideloaded apps
  signed with the same explicit App ID profile share that identity (`docs/DECISIONS.md`).

## Implemented, NOT verified on a device

Ask the owner to test these (iPhone test checklist in `docs/FEATURE_INVENTORY.md`):

0. **Build 111 updater and install fixes** (review rounds of 2026-11-28; also in builds 113–115).
   All pending:
   - **Now, on build 114 or later:** a normal app install (sign any app, Install) finishes. This
     exercises the new Range handling (iOS's real download pattern: one GET or Range requests;
     completion now needs every byte sent).
   - **Updating from build 111 or later** (the new updater runs only then; the owner's iPhone is
     on 114, so updating 114 → 115 is the first chance):
     - Cancel during Sign, then Try Again at once: the log says "Waiting for the cancelled
       attempt to stop…", then it installs once.
     - A failed update install (prompt dismissed until it times out, or the transfer interrupted
       with Airplane Mode for ~30 s), with the sheet closed: Settings no longer says
       "Installing", the indicator returns, Try Again installs once.
     - Starting an ordinary app install while the update waits for the prompt: the update shows
       "replaced" with Try Again.
     - Updates row: "Build N skipped" after Skip This Build; "Installing build N" during the
       install.
     - Verify stays responsive with a 100 MB+ app (CI: 128 MB hashed off the main actor).
0. **Signing identity guards** (build 104, checklist item 13): Compatibility warning for a shared
   App ID, Strict refusal of CertSigner's own bundle ID, per-bundle identity in the log.
0. **Update sheet never blank** (build 106): loading, details, error with Try Again + Share Log, or
   "up to date".
0. **Updater error cases** (checklist item 20): Skip This Build; a certificate from another team is
   refused (needs a second team's .p12, so far only unit-tested); Share Log after a failed download.
1. **Web certificate hand-off** (build 87): re-sign on the page → Install → "Import Certificate into
   CertSigner" → Open → toast "Imported … Ready to sign". Needs installed app ≥ build 87.
2. **Install rewrite:** CapCut, delete + reinstall, install twice, dismiss the prompt (stall UI with
   Reopen Prompt / Try Again), already-installed hints, LaunchServices confirmation (private API
   availability on device unknown).
3. **Accent blends** and the custom-blend UI.
4. **Performance at 120 Hz** on an iPhone 16 Pro Max (Instruments never run — no Mac).
5. **First-launch "Signed with …, expires …" toast** on a real install.
6. Whether the relay's Rate Limiting binding actually enforces 5/60 s on the free plan.

## Known issues (not fixed)

- **Shared identity with explicit App ID profiles:** entitlements come from the profile unchanged
  for every executable, so all apps signed with one explicit profile share its App ID (Keychain,
  App Groups, system UI such as Now Playing). Per-bundle entitlements are deferred until the owner
  has a wildcard or second profile (`docs/DECISIONS.md`).
- **Keychain exposure:** the saved .p12 passwords are readable by apps signed with the same App ID
  and entitlements. Cheapest mitigation proposed, not implemented: encrypt them with a key kept in
  CertSigner's own container.
- **App icon change** shows the iOS alert on iOS 27.2 (accepted).

## Incomplete

- **Updater:** no rollback copy of the current app before updating; `update.json` is not signed.
- **Requested features that don't exist:** "Signed Versions to Keep" setting; grid / layout / font
  settings; Sources filters and sort.
- **Undo** exists only for signed apps (certificates would need Keychain password restore).
- **Web installer vs original spec:** no explicit pruning of disallowed entitlements (profile's
  entitlements used as-is); Keychain access group after a bundle-ID rewrite not tested; max upload
  25 MB instead of 50 MB; desktop browsers can sign and Download, but Install only works on iOS.
- **CI can't redeploy the Worker** until the owner adds `CLOUDFLARE_API_TOKEN` (optional).
- **Docs:** `docs/ARCHITECTURE.md` §4b still describes the updater before builds 102–111 (12 h
  checks, Strict-only signing) and should be refreshed.

Known failing: nothing.

## Remaining work (priority)

1. Prism 2.0 on the owner's iPhone (checklist in `docs/FEATURE_INVENTORY.md`), then the owner's decision on releasing it.
2. Measure on the device: frame pacing, GPU time, battery over a long signing (Instruments or Xcode's gauges need a Mac; MetricKit and the signposts in the app do not).
3. On-device check of the updater fixes since build 111, the web import (build 87) and the install rewrite (lists above).
4. Decide on the Keychain mitigation and, once a wildcard or second profile exists, per-bundle entitlements.
5. Decide what to do about backloop.dev's expired certificate (Fully Local / Automatic).
6. Updater hardening: rollback copy before updating, signed `update.json`.
7. Web installer spec gaps (above); refresh `docs/ARCHITECTURE.md` section 4b.
8. The app icon, when the owner reopens it.
9. Before a release: choose its Xcode. Releases from `main` still use Xcode 26; the private build uses 27, because iOS follows the SDK an app was built with.
10. Optional: let CI deploy the Worker (owner adds the secret in GitHub; never via chat).

## Build → commit map (published releases from `main`)

Build number = "Build IPA" run number, which also counts branch and web-only runs, so it skips.

| Build | Commit | Date | Notes |
|---|---|---|---|
| 1 | `9e8eb20` | 11-07 | Starter project |
| 17 | `bc3a717` | 11-08 | Sources, GET |
| 24 | `41316d2` | 11-08 | `pre-ui-overhaul` |
| 36 | `0f9734f` | 11-08 | UI overhaul stages 1–6 done |
| 38 | `2b7ea00` | 11-08 | Instant deletes, install auto-close toggle |
| 40 | `33e839b` | 11-08 | Certificate details black screen fixed |
| 42 | `74f16a0` | 11-08 | Raw Profile Data |
| 45 | `5b94758` | 11-09 | Signing modes, signing log, XCTest target |
| 48 | `c1e3e12` | 11-09 | Living background, glass shine |
| 51 | `51a626d` | 11-09 | Brighter background |
| 53 | `a237b34` | 11-09 | Sources refresh fix, certificate picker sheet |
| 55 | `73c693f` | 11-09 | Delete animation redesign, Undo |
| 61 | `a249bb2` | 11-09 | Four-part design pass, DESIGN.md |
| 67 | `caac2fb` | 11-09 | Five-issue pass (shapes, icon, install, performance, Liquid Glass) |
| 70 | `b2be2f6` | 11-10 | Accent blends |
| 84 / 85 | `c16a527` | 11-10 | Web installer, first-launch signature toast |
| 87 | `59dcece` | 11-10 | Web certificate hand-off (`certsigner://import`) |
| 90 | `7e747bb` | 11-13 | Light-mode glows, Glow intensity setting |
| 93 | `fecc71c` | 11-13 | In-app updater (`update.json`, update sheet) |
| 94 | `e4c2b1c` | 11-13 | Sources: one row per app (duplicates fixed) |
| 95 / 96 | `5dcf580` | 11-13 | Update signing fix (read-only files made writable); 96 = manual run to test the updater |
| 98 | `dde6b8d` | 11-14 | Icon-change diagnostics (found the SIGTRAP after the private call) |
| 100 | `8fe2b35` | 11-14 | Icon change: nonisolated completion block (crash fix; = branch build 99) |
| 102 | `9e0446d` | 11-14 | Update dot (Settings tab + Updates row) |
| 104 | `2599c66` | 11-14 | Signing identity guards (Strict self-ID refusal, shared-identity warning, per-bundle log) |
| 106 | `35da71d` | 11-14 | Update sheet never blank |
| 107 | `d56ec1b` | 11-14 | Same code as 106 (empty release commit) |
| 109 | `994f9c1` | 11-14 | Update indicator: iOS 26+ count badge, Home card and Updates row from the saved check |
| 110 | `ede07e9` | 11-14 | Same code as 109 (empty release commit, to test the indicator) |
| — | `6120445`, `a71664c` | 11-24/28 | README rewrite, MIT license (`[skip ci]`, no build) |
| 111 | `18c6e2a` | 11-28 | Review fixes: one update run at a time (cancelled signing never publishes or installs), IPA verified off the main actor, temp download cleaned up on cancel, Settings status from the indicator / build being installed, update install failures end "Installing", install-server progress and completion from unique bytes of the whole IPA (Range), CI requires self-update signing |
| 113 | `68acf4a` | 11-28 | Settings scroll fix, first attempt (SwiftUI simultaneous drag); still stuck on the owner's iPhone |
| 114 | `546cdd6` | 11-28 | Prerelease `settings-scroll-test-546cdd6` (branch build): UIKit pan that declines vertical swipes; scroll confirmed on iPhone |
| 115 | `546cdd6` | 11-28 | Same code as 114, released to `main` |
| 118 | `62f15f1` | 12-14 | Prism redesign and motion; the last build for iOS 16 to 25 |

Full list: `gh run list -R risinginvader2007-hub/CertSigner -w "Build IPA" -b main`.

## Corrections to the Hermes handover (audit 2026-11-13)

- The web certificate hand-off is a single commit, `59dcece` (message "WebImport tests"), not
  several commits after `c16a527`.
- The build → commit mapping is recoverable from `gh run list` (table above), contrary to §11.
- backloop.dev's certificate is expired (not mentioned in the handover).
- Node is not on the Bash tool's PATH in the Claude Code environment.
- Releases after build 115 get their own tag (`build-N`) and earlier ones are kept; `gh release view`
  (no tag) shows the release marked Latest, which is what the in-app updater reads.
- `DESIGN.md` (and commit `5bf84b8`'s message) said the background holds still during accent
  changes; the code keeps drifting and redraws for the fade. `DESIGN.md` was corrected.

## Unknown history

- The owner's original numbered specs exist only as summaries.
- The exact content of one reverted, abandoned change (believed to be around background motion).
