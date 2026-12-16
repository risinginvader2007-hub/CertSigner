# CertSigner feature inventory (regression checklist)

Baseline: tag `pre-ui-overhaul` (commit `41316d2`, release build 24).
Every item below must still exist and behave the same after each UI sub-stage.
`[x]` = verified present in code after the stage named in the table at the bottom; device checks are listed separately.
Last brought up to date: 2026-12-15 against Prism 2.0 (branch `prism-2`), from the code; which of these were
tested on a device is tracked in [`STATUS.md`](STATUS.md).

## App shell
- [x] App launches into Home tab; stores wired at launch (certificates, library, signed apps, queue, server certs, sources, toasts, router, importer)
- [x] Tabs: Home, Library, Sources, Settings, Search
- [x] The system's own Liquid Glass tab bar, which shrinks while scrolling down (2.0 needs iOS 26; the custom bar for iOS 16–25 is gone)
- [x] Library tab badge = signed apps expiring/expired
- [x] Haptic on tab switch
- [x] Appearance (System/Light/Dark) and accent colour applied app-wide
- [x] One type family throughout (`DESIGN.md`), scaled with Dynamic Type
- [x] Toast overlay (success / error / warning / info), plain toasts 2.5 s, toasts with Undo 5 s, swipe or tap to dismiss; read out by VoiceOver; none over a signing sheet that already shows the result
- [x] "Open in" / Share → CertSigner: `.ipa` → import + review sheet; `.p12`/`.pfx`/`.mobileprovision` → certificate import sheet; unsupported / unreadable → error toast
- [x] `certsigner://import#…` (from the web installer): imports the certificate, skips duplicates, sets it active, toast "Imported … Ready to sign"
- [x] First launch after a (re)sign: "Signed with <certificate>, expires <date>" toast, once per signature
- [x] One-time animated intro (tap or Skip)
- [x] Motion-responsive lighting: reflections on the certificate follow the iPhone’s movement (Settings → Appearance; off with Reduce Motion, Low Power Mode, heat, in the background and under a sheet). It replaced the animated background in 2.0 and keeps the same saved setting
- [x] Root sheets: certificate import, Review & Sign (from imports), Install (auto-install after signing)

## Home
- [x] Home title says what state the app is in; days left are on the certificate itself, counts under "All certificates" (Settings) and "All N" (signed apps)
- [x] "Needs attention" banner (expiring/expired apps and/or active certificate) → opens Library filtered to attention items
- [x] Importing card with spinner while an IPA is being imported
- [x] Import IPA: tap → Files picker (`.item`), or drop a file anywhere on the certificate or the keys (an IPA goes to review, a .p12 or profile to certificate import), highlight while dragging
- [x] Quick Sign: always on Home; without a certificate it says so and opens certificate import; otherwise picks an IPA and signs it with the defaults
- [x] Certificate stack: up to three, the active one in front. Tap one behind: it comes to the front and is active; tap the front one: its page opens in place. Hold for Open / Sign with This One / All Certificates. "All N certificates" when there are more than three. Accessibility text sizes: one card and "Switch Certificate"
- [x] Signing now: running and failed jobs, tap for the run
- [x] No-certificate card with Add button
- [x] Pull to refresh (reload certificates + signed apps)

## Library
- [x] Empty state "Your library is empty" with action → Home
- [x] Signing section: live jobs (step, percentage), tap for the run; failed jobs with reason and visible Retry, Show Log and Remove, swipe to remove
- [x] Signing log sheet per job (live log, steps, result; Retry for failed; Done; Share signing log)
- [x] Attention-only filter banner ("Showing items that need attention. Tap to show all.")
- [x] Signed Apps section: icon, name, version, certificate used, status badge, expiry countdown
- [x] Row actions: Install, Re-sign, Share (ShareLink); swipe left Delete (shared delete animation, "Deleted <app>" toast with Undo for 5 s), swipe right Re-sign
- [x] Sort & Filter sheet: Sort (date / name / expiry) and Status as sliding controls, Certificate filter with spring checkmark, Clear Filters, "No signed apps match your filters"
- [x] Search signed apps: the Search tab
- [x] Pull to refresh
- [x] Install sheet from a row
- [x] Signed app detail: details card, Install, Re-sign, Share, Share signing log, Delete (pops back first, then the row animates out), "App removed" state

## Review & Sign sheet
- [x] Header: icon, name, bundle ID, version badge, size badge, extension count badge
- [x] No-certificate card → Add Certificate (dismisses, opens import)
- [x] Certificate picker (bottom sheet) + status/type badges + App ID row
- [x] Signing mode sliding control: Compatibility (default) / Strict
- [x] Pre-sign checks list (pass / fail / unknown icons, title, detail; stepper rail, passed checks collapse)
- [x] Warnings card (amber, non-blocking) above the errors card: shared-identity warning (Compatibility + explicit profile for another App ID), no saved password, device not checked
- [x] Strict refuses CertSigner's own bundle ID ("would replace CertSigner"); the suggested bundle ID is never CertSigner's own for another app
- [x] Signing log: "Signed identity per bundle" (application-identifier, team, app groups, keychain groups, get-task-allow, count; flags a shared identity)
- [x] Options: display name, keep original bundle ID toggle (+ bundle ID field when off), version, remove extensions (when any), remove Watch app (when present)
- [x] After Signing: "Install when done" toggle (also persists the setting)
- [x] Error list; with a problem the key reads "Show What to Fix" and moves to the checks
- [x] Quick Sign / Sources GET: auto-start when checks pass, warning toast otherwise
- [x] Cancel; staged IPA discarded if the sheet closes without signing
- [x] On sign: queue job; the sheet turns into the signing screen. Hide keeps signing; the running row on Home and in Library opens it again. Closing it returns to where the signing was started

## Install sheet
- [x] App icon, version and bundle ID while installing and when it failed; method description
- [x] Status icon per phase, status text (incl. transfer %), stage list (server → prompt → transfer → install) with progress bar
- [x] What went wrong and the next step on failure, Show Log in every phase (with Share), Try Again, Install Settings, Done / Cancel
- [x] One app-wide install session (re-shown sheet keeps the running install); each attempt uses a fresh port and path
- [x] Stalls: "iOS hasn't asked for the app yet" (15 s) / "Waiting for iOS to download the app" (30 s) with Reopen Prompt and Try Again; 180 s overall timeout; 30 s transfer stall fails
- [x] Install confirmed through LaunchServices (when available); "already installed" hint (update in place / different team)
- [x] Semi-Local: checks `api.palera.in` first, falls back to Fully Local when it's down (setting, on by default)
- [x] Share Install Log
- [x] Auto-close ~1 s after a successful install (Settings → Install → "Close install sheet automatically", on by default); failures never auto-close

## Certificates
- [x] List with glyph, nickname, team, status; context menu Set as Active / Delete (shared delete animation; no Undo for certificates)
- [x] Empty state "No certificates" + import action; Import certificate toolbar button; pull to refresh
- [x] Import sheet: nickname, .p12 picker, .mobileprovision picker, password, Import (validates password, keychain), Cancel; prefilled from shared files
- [x] Detail: Set as Active, This Device check (UDID in profile / Open Settings), Provisioning Profile, Signing Certificate (matches profile), Password (Change), Devices, Entitlements, Raw Profile Data (application-identifier + source key, team ID, type, App ID), Rename (alert), Change Password (alert), Delete (pops back first, then animates), "Certificate removed" state; Sign an App uses that certificate for the one app without making it active

## Sources
- [x] Empty state + Add Source; toolbar + and Edit (reorder)
- [x] All Apps row (count) → combined searchable list
- [x] Source rows: icon, name, app count / updated time, refresh spinner, error text; swipe Remove / Refresh; context menu Refresh / Copy Source URL / Remove
- [x] Add Source sheet: URL field, Paste from Clipboard, Add (validates, loading state, error + shake), Cancel
- [x] Source page: header (icon, host, subtitle, error, app count, Website link), search, pull to refresh
- [x] App rows with GET pill → download (progress ring, tap to cancel) → sign & install
- [x] One row per app (sources that list each version as its own entry are merged per bundle ID); "N versions" after the details; Get disabled with the reason when the latest has no usable download
- [x] App detail: header badges, Get / Download & Review, download progress card (bytes, speed, Cancel), What's New, About (More/Less), Screenshots, Versions (newest first; version, build, date, size, minimum iOS, "Latest" badge; per-version GET; menu: Sign & Install, Download & Review, Copy Download Link; show all), Information
- [x] Auto refresh every 30 min on appear; refreshes owned by the store (never shown as "cancelled"), 20 s timeout, one retry, ETag / Last-Modified
- [x] Loading skeleton, empty state, plain-language error with Retry and Details; offline: the saved copy, its age and Retry
- [x] Downloads of files ≥ 8 MB use up to 8 parallel connections

## Search (iOS 26 tab)
- [x] Signed apps, Sources apps, Certificates sections; before typing, the apps signed last; no-results text; navigation to detail screens

## Settings
- [x] Certificates section: active picker, list link, Add Certificate
- [x] Signing: Signing mode (sliding control), Install after signing, Delete original IPA, Remove extensions by default, Keep bundle ID by default
- [x] Install: Close install sheet automatically toggle; Install Method & Server → method sliding control, Semi-Local fallback toggle, backloop.dev update, public cert status, My Certificate (hostname, PEM files, save/remove), tips
- [x] This Device: UDID field, Clear UDID
- [x] Appearance: Theme sliding control (System / Light / Dark, one cross-dissolve), Accent picker with Solid / Blended switch (16 blends), custom blends (two colour pickers, long-press delete), motion-responsive lighting toggle, Light (Low / Normal / High sliding control, stored separately for light and dark), App icon picker (Ocean / Sunset / Mint / Midnight, no system alert where supported)
- [x] Storage dashboard: one bar, device free space, five categories with detail screens (sort, swipe delete, Delete All), Clear Cache, Remove Unused IPAs, Clear Log with "Freed …" toasts, tips
- [x] Diagnostics: Export Log File (ShareLink, preparing state), Clear Log
- [x] About: version, Updates row (status → update sheet), Check for updates automatically, Source on GitHub link
- [x] Update sheet: build, size, date, What's new, Signs with (certificate, team, expiry, bundle ID kept), checks, Update / Skip This Build; Download → Verify → Sign → Install progress, Reopen Prompt, Try Again, Cancel; never blank: "Checking for updates…" / "Loading build N…" with a spinner while the details load (it loads them itself when opened, or waits for a running background check), "Couldn't check" with Try Again + Share Log, or "up to date"
- [x] Home card "CertSigner build N is available" (from the saved check at launch; notes line once details load); "Updated to build N" toast after the update
- [x] Update indicator: the system tab bar's red count badge "1" on Settings (an empty badge isn't reliably drawn there); a red dot next to the Updates row (whose status reads "Build N available"); the Home card. All four follow one state, shown at launch from the saved last check (no network wait); quiet re-check on launch and each return to the foreground (at most once a minute, off when "Check for updates automatically" is off); hidden for a skipped build, while installing, and once the installed build catches up; a failed check keeps the saved state; pop-in (fade only with Reduce Motion). Log: "update dot: show=… installed=… savedLatest=… skipped=… installing=… source=…"
- [x] Pull to refresh

## Web installer (`web/`, `worker/`)
- [x] Pick `.p12`, password, `.mobileprovision`; profile facts; checks (password, expiry, certificate in profile) block signing with the reason
- [x] Signs CertSigner in the browser (WebAssembly zsign in a Web Worker); nothing but the signed IPA is uploaded
- [x] Install (iOS, through the relay) / Download signed IPA; share log; Start Over
- [x] Import Certificate into CertSigner (iOS only) → `certsigner://import#…`

## Sub-stage verification log
| Stage | CI run | Inventory re-checked |
|---|---|---|
| 0 — inventory | — | baseline (162 control/flow markers in code) |
| 1 — design system, tokens, motion | 42506499158 ✅ | all present |
| 2 — tab bar, Home | 42506851863 ✅ | all present |
| 3 — Library, signed apps, signing/install progress, Sources lists | 42507298043 ✅ | all present |
| 4 — review sheet, Certificates, import | 42507744763 ✅ | all present |
| 5 — Settings, sheets, toasts, empty/loading | 42508094893 ✅ | all present; Theme `Picker` replaced by `GlassSegmentedControl` (same options, same setting, labelled "Theme") |
| 6 — launch/intro, accessibility, performance, docs | 42508508673 ✅ | all present; built Info.plist has `UILaunchScreen.UIColorName = LaunchBackground` |
| Builds 38–87 (catch-up, 2026-11-13) | 42836969298 ✅ (build 87) | inventory updated from the code; Theme control is now `SlidingSegmentedControl`; delete "dissolve" replaced by the shared delete animation |

Automated check after stage 6: every Button / Label / Toggle / Picker / sheet / swipe / context-menu / dialog / alert / refresh / search / drop / share / navigation marker from `pre-ui-overhaul` still exists (162 → 166; additions: intro Skip + accessibility labels; one replacement: Theme picker → glass segmented control).

## iPhone test checklist (Prism 2.0)

Nothing in this list has been confirmed on an iPhone for 2.0 unless it says so. Results for the previous
design are in Git (this file before 2026-12-15).

**Look and motion**
1. First launch: the intro plays once (tap or Skip); on the next launch it doesn't.
2. Home: tilt the iPhone; the certificate's reflections follow it smoothly and rest when the phone is still. A finger on the certificate leads the light.
3. Open a sheet over the certificate, switch tab, turn on Low Power Mode: the light stops each time and comes back.
4. Open the certificate from Home and from Certificates, light and dark: it stays in view the whole time, no black, no jump. Back with the chevron, with a swipe from the edge, and by swiping halfway and letting go. Tap fast, several times.
4a. Tap the certificate at its corners, on the lens, on the empty parts: it opens every time.
4b. Home with two or more certificates: tap one behind; it comes to the front, one light tick, and the status and keys below follow at once. Tap quickly between them. With Reduce Motion they cross-fade.
4c. Start signing from Import IPA, Quick Sign, Re-sign (Home, Library, an app's page), a source's Get and a certificate's Sign an App: the signing screen comes up by itself every time, with the app's icon in the lens, the steps lighting in order and one success tick. Hide it and open it again from the row.
5. Settings → Appearance: System / Light / Dark change the whole screen in one fade, no flash. The same from Control Center.
6. Accents and a custom blend (create, long-press to delete); Light Low / Normal / High; the app icon.
7. A long signing run: the dial and the travelling light stay smooth; the ring closes only when the app is saved.
8. Scroll Library, a big source and Search: no stutter.

**Features**
9. Home: drop an IPA, a .p12 and a profile on the certificate or the keys. With no certificate, Quick Sign opens certificate import.
10. Sign sheet with a problem: "Show What to Fix" moves to it. Sign: Library and the run show the same step.
11. A failed signing: the reason, Retry, Show Log, Remove.
12. Install: bundle ID and version shown; install the same app twice; dismiss the iOS prompt (stall message, Reopen Prompt, Show Log); Share Install Log.
13. Signing modes: Compatibility signs an app with extensions and keeps its bundle ID; Strict blocks an App ID mismatch. With an explicit profile, Compatibility warns and still signs.
14. Certificates: make another one active. Sign an App from a certificate's page: the active certificate stays the same. Wrong password on import: a clear message.
15. Library: swipe left Delete, right Re-sign; Share, filters, search; Undo within 5 seconds.
16. Sources: add one; merged apps say "N versions", newest first; Get signs and installs; in Airplane Mode the saved copy, its age and Retry.
17. Storage: categories, Clear Cache, Remove Unused IPAs. Export Log shows "Preparing" first.
18. Update (needs a newer release): notes, certificate with team and expiry, bundle ID kept, checks → Update. Drag the sheet up during the run: it stays there. Decline the iOS prompt, then Try Again. Skip This Build hides it.
19. Web installer → Import Certificate into CertSigner → the certificate is active. In Chrome it asks which iOS the iPhone has.
20. Updating from build 118: certificates, apps, sources, accent and settings are all still there.

**Accessibility**
21. Largest text: Home, Certificates, the sign sheet, Updates (full height). VoiceOver reads the signing step. Reduce Motion (fades only), Reduce Transparency, Increase Contrast.
