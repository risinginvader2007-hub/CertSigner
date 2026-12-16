# CertSigner design system: Prism 2.0

The approved direction is Round 8 (owner approval, December 2026). It replaces Prism (build 118)
everywhere; nothing of the older look is mixed in. The approved drawings live in the local,
Git-ignored `design-lab/`. Minimum system: iOS 26; iOS 27 is the one to optimise for.

## Idea

**The certificate is the glass.** One machined slab with a lens that shows the days left, drawn in
Metal, and the same optics as the dial that does the signing. Everything around it is matte: a lit
ground, ink, hairlines, and covers made from each app's own icon. Colour comes from the icons and
from state, never from decoration. System chrome (tab bar, toolbars, sheets, switches, segments) is
the system's own Liquid Glass.

## Where things are

| File | Holds |
|---|---|
| `Components/DesignTokens.swift` | Colours (`Prism`), `Space`, `Radius`, metrics, `PrismText` roles (`.prismText`), figures (`.prismFigure`) |
| `Components/Accent.swift`, `Theme.swift`, `ThemeStore.swift` | Accents and their contrast correction, stored settings, `AppearanceSwitch` |
| `Components/DesignSystem.swift` | `PrismScreen` / `PrismChrome`, fields, bottom keys, delete motion, empty-state entrance |
| `Components/PrismRows.swift` | Rows, groups, section headers, app rows, facts, `PrismReadout`, `PrismStatement`, `PrismNote` |
| `Components/PrimaryButton.swift` | The one button family `.app(...)`, `KeyPair`, `RowPressStyle` |
| `Components/Prism/` | `PrismOptics.metal`, certificate card, chip, row and slot, signing arc, ground, the light |
| `Components/CoverView.swift`, `Services/CoverArt.swift`, `CoverStore.swift` | Covers |
| `MotionLab/UI/PrismMotion.swift` | Every spring and duration, by intent |

## Colour

| Token | Light | Dark | Use |
|---|---|---|---|
| `ink` / `ink2` | `#1A1918` / `#595551` | `#F2F0EC` / `#A9A6A1` | Text; second line. There is no third grey |
| `ok` / `warn` / `bad` | `#1B5E3C` / `#8F3D05` / `#A01C1C` | `#7FD6A4` / `#FFB25E` / `#FF9089` | State, always with a word |
| `keyTop` → `keyBottom` | dark key | light key | The primary button only |
| `groundSolid` | `#ECE8E5` | `#242424` | Ground without its light (Reduce Transparency) |

- The accent (Cobalt unless changed) marks progress and what is selected. Never titles, rows or icons.
- `Accent` moves any colour away from the ground until it is readable: text at least 4.5:1, marks 3:1.
  `AccentTests` measures every accent and every ink on the least favourable ground.
- Words on a cover are measured on the finished picture (4.6:1 small, 3.1:1 title); the cover darkens
  until they pass.

## Type

SF Pro only. Titles and names use a slightly wide cut, figures the compressed one, identifiers mono.
Every role scales with Dynamic Type. A readout is a large narrow figure with its meaning beside it
(`212` / *days left*): one per screen, for the number the screen is about.

## Layout

- Page margin 20; buttons, fields and segments stand 4 further out (`.prismEdge()`). Rows 50 high.
- Plain rows and hairlines on the ground. No cards around lists, no icon tiles, no pills.
- A page about one app opens with its cover. Page titles slide into the bar as they scroll away.
- Library is in date order: the next app to stop opening is first, on one channel that is amber up to
  the last urgent day.

## Controls

- **Buttons** have 14 pt corners: 50, 42 and 34 high. `primary` is machined ink, one per screen;
  `secondary` is a quiet fill; `destructive` a quiet fill with red words; `cover` for keys on covers;
  `text` for small ways out. Pressing sinks the key and changes its light; Reduce Motion keeps the light.
- **Two keys side by side**: `KeyPair`. They stack when the words no longer fit.
- **Choices**: the system's segmented control; a menu at accessibility sizes.
- **Deleting** asks first when it can't be undone, offers Undo when it can.

## Rules

1. State is a word plus colour, never colour alone.
2. Progress is true. Measured work fills; unmeasured work travels; the ring closes only when the
   signed app is saved. No invented cancel: leaving a signing is called Hide.
3. Every list has a loading, an empty and a failed state. A failure says what happened, what still
   works, and has one way on.
4. 44 pt targets. Every icon-only button has a label. One VoiceOver element per row.
5. Reduce Motion: cross-fades. Reduce Transparency: solid ground. Increase Contrast: stronger inks.
   Accessibility text sizes: rows stack, figures stop growing before they push the words away.
6. Never draw by hand what the system draws.
7. Copy is short and plain: what happened, then what to do. Sentence case, title case on buttons.

## Motion

One table, `PrismMotion.animation(_:)`, by what is happening: press, release, selection, settle,
navigation, sheet content, progress, list edit, appearance. Springs continue from where a thing is.

- The certificate's light follows tilt (30 Hz, with a dead zone, about 4 pt of travel) or a finger.
- App icons zoom into their page. The certificate never leaves: it stays where it lies and its page
  appears under it.
- Home's stack: a tap on a certificate behind draws it out and lays it on top; a tap on the front one
  opens it. Press anywhere on the card.
- Signing has its own screen, wherever it was started. Steps light one after the other; the ring closes
  when the app is saved.
- Light and dark dissolve per window (`AppearanceSwitch`). No picture of the old screen.
- Haptics come from committed events, once: a selection that changed, a saved signature, a failure.

## Performance

- The certificate's optics are one Metal pass; nothing is drawn per frame unless the light moves.
- Decoration stops when it is offscreen, covered by a sheet, in the background, in Low Power Mode,
  with Reduce Motion, or when the phone is hot (`PrismLiveliness`).
- The ground is still. Covers are made once per icon, off the main thread, and kept in Caches.
- Pictures from sources are capped at 12 MB and decoded at the size they are shown.
- Never publish per frame from an object the whole tree reads.
- 120 Hz is a goal, not a claim, until Instruments has measured it on the iPhone 16 Pro Max.
