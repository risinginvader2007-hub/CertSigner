# CertSigner design system: Prism

Prism is the approved visual identity (owner approval 2026-12-07). Visual acceptance references
are the local, Git-ignored renders in `design-lab/shots/PrismF-*.png`; the full specification is
`design-lab/PRISM-SPEC.md`. The previous design lives in Git history (builds up to 115).

**Status:** native implementation in progress on branch `redesign`. Implemented: tokens,
materials, the button family, the legacy tab-bar lens, cards, the Home slice, the signing
instrument. Every other screen still shows the previous look until Milestone 6. Nothing here
is verified on CI or on the iPhone yet (see `design-lab/PROGRESS.md`).

## Identity

Engineered optical glass lit by one key light from the top-left. Content sits on a pearl (light)
or obsidian (dark) ground. The functional layer that floats above content is Liquid Glass.
**Spectral colour is earned**: only where light leaves glass on signature objects (certificate
slab, signing instrument, progress) and as a faint tint inside the lower-right rim of the primary
button and the selected lens. Never a separate line or underline.

## Files (Claude owns appearance; Codex owns `MotionLab/`)

| File | Holds |
|---|---|
| `Components/DesignTokens.swift` → `enum Prism` | The one tokens file: ink, status, spectrum, lines, wells, radii, metrics, button heights, type |
| `Components/Prism/PrismMaterials.swift` | M0 `PrismGround`, `PrismRim`, `PrismSpectralRim`, M1 `prismContent`, M2/M3 `prismGlass`, M4 `PrismLens`, `PrismTone`, `PrismStatusPill` |
| `Components/Prism/PrismCertificateSlab.swift` | M5 certificate slab, lifetime timeline, `IconLight` + `PrismLitIcon` |
| `Components/Prism/PrismSigningRing.swift` | Spectral signing instrument + `SigningJobMotion` adapter |
| `Components/PrimaryButton.swift` | `AppButtonStyle` / `.app(...)` / `PrimaryButton`: the one capsule button family |
| `Components/Card.swift` | `Card`, `cardBackground`, `CardSurface` → Prism M1 |
| `MotionLab/Core`, `MotionLab/UI` | Codex's motion layer: `PrismMotion` timing, `PressPose`, `SigningMotionSession`, `PrismTransitionID` zooms |

## Materials

| Tier | Use | iOS 26+ | iOS 16–25 | Reduce Transparency |
|---|---|---|---|---|
| M0 Ground | screen background | static washes + caustic, rasterized once | same | solid `groundSolid` |
| M1 Content | cards, rows, groups | fill + neutral rim + one shadow (no blur) | same | solid `surfaceSolid` |
| M2/M3 Functional | tab bar, search, toolbar, secondary + icon buttons, action groups, toasts | `glassEffect` (`.interactive()` when tappable); system tab bar, toolbars and sheets | `.ultraThinMaterial` + rim + top glow | solid surface |
| M4 Lens | selected tab / segment in custom fallback controls | native selection glass only | `PrismLens` (spectral tint inside its own rim) | solid |
| M5 Signature | certificate slab, signing instrument | custom (not system glass) | same | solid; spectrum removed |

One shadow per surface, never per row. No blur in lists. Liquid Glass never on content. An
expired certificate's slab loses its spectrum (saturation 0) and says "Expired" with a glyph.

## Tokens (`Prism`)

- **Ink** `ink`/`ink2`/`ink3`/`ink4`: light `#0B1020 #4A5163 #6B7285 #9AA0B0`, dark `#F4F6FB #A8AFC0 #878EA1 #5E6476`.
- **Status** `ok`/`warn`/`bad` (light/dark): `#0E8A5F/#4CD6A0`, `#A35F00/#FFBE5C`, `#D12F45/#FF6B7A`. Always glyph + word + colour.
- **Spectrum** `#FF7C98 #FFC071 #F6DE6A #6FDCA6 #5CCBF6 #7887FF #B497FF` (`spectrumLoop` for angular gradients).
- **Radii** tile 8 · field 16 · row 20 · small card 22 · card 24 · slab 30 · capsule for every control.
- **Spacing** the existing `Space` grid (4 · 8 · 12 · 16 · 20 · 24 · 32); margin 16; rows ≥ 52 (64 app rows); targets ≥ 44.
- **Type** SF Pro (system default; `roundedDesign()` no longer forces Rounded), Dynamic Type text styles.
  Readouts: light weight, tabular, −2.2 tracking, sized by `@ScaledMetric`. Identifiers: monospaced footnote.
- **Buttons** large 54 · medium 44 · small 34 (44 pt hit area).

## Components

- **Buttons** (`.buttonStyle(.app(kind, size:))`, `PrimaryButton`): `primary` smoked crystal
  (light) / pearl crystal (dark) with the rim tint, one per screen; `secondary` glass (red label
  and rim in a red-tinted context = destructive glass); `destructive` filled confirm. Press: scale
  0.97 + gloss dims + shadow contracts, driven by Codex's `PressPose` from `isPressed` (retargets,
  never jumps); Reduce Motion keeps the gloss change without scaling. Disabled: well fill, ink4.
- **Tab bar**: iOS 26 system `TabView` (native Liquid Glass, Search role). iOS 16–25:
  `FloatingTabBar` with one sliding `PrismLens`. No underline.
- **Certificate slab** (`PrismCertificateSlab`): header tile + "Active certificate" + status pill,
  name, days-left readout, team ID + expiry, 12-segment lifetime (elapsed ink, remaining spectral).
  On Home it is one link to the certificate detail (zoom on iOS 18+).
- **Signing instrument** (`PrismSigningRing`): tick bezel, recessed track and optical well drawn
  once; spectral arc with light core and bead; indeterminate comet while zsign runs (its progress is
  not measurable); success only from the committed signed app (ring closes, one sweep, badge).
- **Recently signed**: 128 × 168 M1 cards with the icon lit by its own average colour.
- **Status pill**: dot (healthy) or glyph (warn/bad) + word on a faint tone wash.

## Rules

1. Status never by colour alone: glyph + word. Healthy rows show plain days; warn = clock + amber;
   expired = x + red.
2. Two shapes: actions are capsules (`AppButtonStyle`); navigation and information are rows in
   M1 cards. 44 pt targets; icon-only buttons have VoiceOver labels.
3. Identifiers use `.identifierText()`; certificates show `displayName`, the ID as secondary text.
4. Every list has loading, empty and error states. Copy is short and plain.
5. Numbers that change use `.numericTransition()` and tabular digits.
6. Native first on iOS 26: system tab bar, toolbars, sheets, `Picker(.segmented)`, `Toggle`,
   `Slider`, `glassEffect`. Never rebuild by hand what the system draws; if a Prism detail fights
   native glass, the detail goes. iOS 16–25 get the material fallbacks with the same structure.
7. Accessibility: Dynamic Type (rows are minimums, layouts wrap via `ViewThatFits`), VoiceOver
   labels and one element per action, Reduce Motion (cross-fades, no compression or sweeps),
   Reduce Transparency (opaque surfaces), Increased Contrast (ink rims).

## Motion (with Codex; timing in `MotionLab/UI/PrismMotion.swift`)

Springs retarget from the current value; one owner per animated value; transforms and opacity
only. Press 90 ms ease-out / release spring 0.32/0.72; selection 0.38/0.78; navigation and shared
elements 0.46/0.88. No decorative loops: the only loop is the indeterminate comet while real work
runs. Nothing animates hidden, inactive, in Low Power (decorative) or offscreen. Business
operations never wait for animations; completion effects play once per committed attempt.
Haptics: one owner per event (signing success/error stays with `SigningJob`).

## Performance rules

- Static optics are rasterized once (`drawingGroup` on the ground, the slab surface and the dial
  face); only the arc, bead and readout update while signing, inside a `TimelineView` that pauses
  when nothing moves.
- One blur per floating control, none in lists. Shadows on one base shape, never per row.
- Never publish per frame from an `ObservableObject` the whole tree reads.
- 120 Hz is a target, claimed only after Instruments on the iPhone 16 Pro Max.
