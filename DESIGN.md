# CertSigner design system: Line

The app's one visual language (approved as Line v10.2, December 2026). The approved reference lives
outside the repository; this file holds the rules, the code holds the values.

## Idea

Every element has one job, and its form says which:

- **Lines carry information.** The fingerprint on a certificate, large numerals, the stop dates, the
  marks of a run. A line that measures nothing isn't drawn.
- **Solids act.** Keys, knobs, thumbs: what can be pressed is raised.
- **Recesses hold.** Tracks, wells, fields: what takes something is let in.
- **Crystal sees.** The certificate's lens and the signing instrument, and nothing else.
- **One light points.** The accent marks today, what is on, what is being done.

The certificate is the centrepiece. It is never made small as decoration: elsewhere it is a name, a date
and, where it is chosen, a chip of its own material. Light is predominantly light and dark predominantly
dark; both are designed, neither is derived.

## Where things are

| File | Holds |
|---|---|
| `Components/DesignTokens.swift` | Colours (`Prism`), `Space`, `Radius`, `Metrics`, type roles (`.prismText`), tiles and recesses (`.prismTile`, `.prismRaised`, `.prismRecess`) |
| `Components/Accent.swift`, `Theme.swift`, `ThemeStore.swift` | Accents and their contrast correction, stored settings, `AppearanceSwitch` |
| `Components/DesignSystem.swift` | `PrismScreen`, `PrismChrome`, list styles, fields, bottom keys, delete motion, empty-state entrance |
| `Components/PrismRows.swift` | Groups, rows, app rows, facts, `PrismReadout`, `PrismStatement`, `PrismNotice` |
| `Components/PrimaryButton.swift` | The one button family `.app(...)`, `KeyPair`, press styles |
| `Components/SlidingSegmentedControl.swift` | The one control for a choice among a few |
| `Components/Prism/LineFigure.swift` | Numerals made of lines: how a digit becomes strokes, how one number becomes the next |
| `Components/Prism/PrismOptics.metal`, `PrismOptics.swift` | The certificate's slab and crystal, the signing instrument |
| `Components/Prism/` | Certificate card, stack, the place it opens in, the light |
| `Views/Library/LibraryTimeline.swift` | The stop dates as data: groups, lanes, scale, stops, words. `LibraryTimelineView` only draws it |
| `MotionLab/UI/PrismMotion.swift` | Every spring and duration, by intent |

## Colour

| Token | Light | Dark | Use |
|---|---|---|---|
| `ground` | `#EDEDEA` | `#050506` | The page |
| `tile` | `#F9F9F7` | `#111214` | What lies on it |
| `raised`, `keyFace`, `thumb` | `#FFFFFF` | `#191A1D`, `#222327`, `#2A2B2F` | What can be pressed or slides |
| `recess` | `#E3E3DF` | `#08090A` | Tracks, wells, fields |
| `ink`, `ink2`, `ink3` | `#0F1012`, `#55575C`, `#626469` | `#EDEDEA`, `#A2A3A7`, `#8E9095` | Text; second line; small labels and disabled |
| `signal` | `#BE3812` | `#FF6A3D` | Something needs doing. Always with a word |
| `ok` | `#1E7A4C` | `#3FCB84` | It worked or it fits. Always with a word |

- There is one signal, not a scale of warnings.
- The accent (Cobalt unless changed) marks today, switches, selection and the running step. Never titles or
  icons. `Accent` moves any colour away from the ground until it is readable: text 4.5:1, marks 3:1.
  `AccentTests` measures every accent and ink on the least favourable ground.
- A blended accent is shown as its colours side by side with a hard edge, never as a gradient.
- Increase Contrast has its own, stronger values for inks, lines and signal.

## Type

SF Pro. Titles and names stand slightly wide; identifiers are monospaced. Numbers a screen is about are
drawn in lines (`LineFigure`, `PrismReadout`): one per screen. Every other number is monospaced digits.
Every role scales with Dynamic Type.

## Layout

- Margins: 20 for tiles, keys and the certificate, 24 for text on the ground, 16 inside a tile. Tiles have a
  24 pt corner, fields 16, wells 18.
- Rows that belong together lie on one tile with hairlines between them. A tile never lies on a tile.
- One way to show an app (`AppRow`), one for a fact or a setting (`PrismRow`), one for a group (`PrismGroup`).
- Library is in date order under the day each app stops opening. The chart, its header, the filter, the rows
  and the list of dates are made from one `LibraryTimeline`.

## Controls

- **Keys**: 56, 44 and 34 high (34 only beside a 44 pt target area). `primary` is solid ink, one per screen (Home has two equal ones); `secondary` a raised key;
  `destructive` a raised key with signal words; `text`, `quiet` and `destructiveText` for small ways out.
  A pressed key sinks; Reduce Motion keeps the change of light.
- **Two keys side by side**: `KeyPair`, with a share of the width each. They stack when words no longer fit.
- **Switches and segments** have a solid knob in a recess. A menu replaces segments at accessibility sizes.
- **Liquid Glass** belongs to the system: tab bar, navigation bar, toolbars, sheets, menus. Content has none.
- **Deleting** asks first when it can't be undone, offers Undo when it can.

## Rules

1. State is a word plus colour, never colour alone.
2. Progress is true. A measured step fills its marks; one nobody can measure says so and moves only when the
   signer reports something. The ring closes only when the signed app is saved. Leaving a run is called Hide.
3. Every list has a loading, an empty and a failed state. A failure says what happened, what still works, and
   has one way on.
4. An expired certificate can be looked at but never becomes the default. Choosing one for a single app never
   changes the default.
5. 44 pt targets. Every icon-only button has a label. One VoiceOver element per row; a chart has a sentence and
   can be stepped through.
6. Reduce Motion: cross-fades and fixed light. Reduce Transparency: no reflections in the crystal. Accessibility
   text sizes: rows stack, the stack becomes one card and a button, figures stop growing before words are cut.
7. A source address can hold a secret. Lists, messages, spoken labels and logs show its server and path only.
8. Never draw by hand what the system draws.
9. Copy is short and plain: what happened, then what to do. Sentence case; title case on buttons.

## Motion

One table, `PrismMotion.animation(_:)`, by what is happening. Springs start from what is on screen and can
be interrupted. Nothing moves for decoration.

- The certificate's light follows tilt (with a dead zone, a few points of travel) or a finger, and comes back.
- A card behind is drawn out of the stack, the others close up, and it is laid in front. The front one opens
  where it lies and its page appears under it.
- A finger on the timeline chooses; the page under it stays where it is. Numbers become each other line by line.
- The instrument is one dark object in light and dark: dial, marks and lights are the same, only its rim, its
  glass and its shadow take the room. It lights mark by mark. When the app is saved its four parts join and one light goes round once.
- Haptics come from committed events, once: a choice that changed, a signed app, a failure.

## Performance

- Certificate and instrument are one Metal pass each and drawn only when their picture changes (a mark lit, the
  light moved). Digits are read into lines once and kept.
- The light's sensor and everything live stops offscreen, under a sheet, in the background, in Low Power Mode,
  with Reduce Motion or on a warm phone (`PrismLiveliness`).
- The timeline's layout is worked out once for its apps; a finger only picks from it.
- Pictures from sources are capped at 12 MB and decoded at the size they are shown.
- Never publish per frame from an object the whole tree reads.
- 120 Hz is a goal, not a claim, until Instruments has measured it on the iPhone 16 Pro Max.
