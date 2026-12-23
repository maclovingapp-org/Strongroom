# Strongroom design system: Door Plate

Strongroom draws its own interface (no Liquid Glass, no system materials, no SF Symbols or SF in its own
windows) while staying a native Mac app: SwiftUI with AppKit where it behaves better, real menus with every
shortcut, standard window behaviour, VoiceOver, the keyboard, Light and Dark, Increase Contrast, Reduce Motion
and a text size setting. Code: `App/Sources/Design/DesignSystem.swift` (tokens), `Controls.swift`
(controls), `Glyphs.swift` (icons). Views never use literal colours, sizes or fonts.

## The idea (decided 13 Nov 2026, while the owner was away; up for review)

A strongroom door plate: heavy, quiet and exact. Near-black green and warm paper, one brass accent, wide
confident titles, generous space, flat colour only. The **locked state is the door itself**: a full-height
near-black green plate with the brass ring, two thrown bolts and a keyhole from the app icon, the vault's name
in wide type, and the password field. It stays dark in Light mode too, so a locked vault never looks like an
open one. When a vault unlocks the bolts slide back into the ring (Reduce Motion: no slide).

## The icon (first, and the palette comes from it)

`design/icon/render-icon.swift` draws it as vector artwork on a 1024 grid and writes the three PNGs of
`App/Resources/AppIcon.icon` (light, dark, tinted; no glass, no shadow, no specular, as Fontwell ships its
icon). A brass ring (the door), two bolts thrown out of it (locked), a keyhole, on near-black green #10261F
(dark appearance #08130F). Brass #C9A24A (#D4AE57 dark). No metal texture, no gradients, no fake 3D.

## Colour roles

| Role | Used for |
|---|---|
| `ground` | The window. Solid, never translucent. |
| `panel` | The vault list, the status bar, banners. |
| `raised` | Hover, onboarding groups. |
| `field` | Text fields, segmented tracks, secondary buttons. |
| `selection` | Selected rows and tiles (with a 3 pt brass bar or a 2 pt brass outline, so selection is not colour alone). |
| `rule` | Decorative hairlines only (never the only edge of a control). |
| `control` | Outlines of fields, secondary buttons, check boxes, switches (3:1). |
| `focus` | Keyboard focus rings, 2 pt, in a blue that is not the accent. |
| `ink`, `ink2`, `ink3` | Text: primary, secondary, tertiary. |
| `brass`, `onBrass` | The one accent: the primary button of a screen, switches when on, progress, the selection bar, drop targets. |
| `brassText` | Brass as text: folder glyphs, "Locked", links, counts of open files. |
| `danger`, `ok` | Errors and confirmations, always with a glyph and words. |
| `plate*` | The door plate (locked vault). Always dark, in both appearances. |

### Values

| Role | Light | Dark | Light HC | Dark HC |
|---|---|---|---|---|
| `ground` | #F2EFE7 | #0B1613 | #F7F5EF | #050C0A |
| `panel` | #E7E3D8 | #0F1D19 | #E4DFD2 | #0A1512 |
| `raised` | #FBF9F4 | #152722 | #FFFFFF | #13241F |
| `field` | #FFFFFF | #0F1D19 | #FFFFFF | #0A1512 |
| `selection` | #EADFC3 | #2B3424 | #E3D3AA | #34402A |
| `rule` | #CDC6B5 | #24382F | #8D8571 | #5F7468 |
| `control` | #7D7664 | #6E7F76 | #5A5445 | #93A49B |
| `focus` | #1F5FA8 | #7FB2F0 | #0B4A94 | #A5CBFA |
| `ink` | #0F1E19 | #ECE7DB | #000000 | #FFFFFF |
| `ink2` | #3D4B45 | #B9BFB5 | #24302B | #DCE0D8 |
| `ink3` | #505C56 | #949D94 | #36423C | #C0C8BF |
| `brass` | #A07828 | #D2AC57 | #8E6A1C | #E2C075 |
| `onBrass` | #17130A | #17130A | #FFFFFF | #000000 |
| `brassText` | #71530F | #DDB967 | #5C430A | #EBCB80 |
| `danger` | #A8321F | #F08A78 | #8A2312 | #FFA898 |
| `onDanger` | #FFFFFF | #1A0805 | #FFFFFF | #000000 |
| `ok` | #28634A | #86CBA6 | #1D5139 | #A6E0C0 |
| `plate` | #08120F | #08120F | #030806 | #030806 |
| `plateRaised` | #12201B | #12201B | #0D1814 | #0D1814 |
| `plateRule` | #2A3D35 | #2A3D35 | #5F7468 | #5F7468 |
| `plateInk` | #ECE7DB | #ECE7DB | #FFFFFF | #FFFFFF |
| `plateInk2` | #B9BFB5 | #B9BFB5 | #DCE0D8 | #DCE0D8 |
| `plateBrass` | #D2AC57 | #D2AC57 | #E2C075 | #E2C075 |
| `plateBrassText` | #DDB967 | #DDB967 | #EBCB80 | #EBCB80 |
| `onPlateBrass` | #17130A | #17130A | #000000 | #000000 |
| `plateControl` | #6E7F76 | #6E7F76 | #93A49B | #93A49B |
| `plateDanger` | #F08A78 | #F08A78 | #FFA898 | #FFA898 |
| `plateFocus` | #7FB2F0 | #7FB2F0 | #A5CBFA | #A5CBFA |

### Contrast (WCAG 2.2), measured

Every text colour reaches 4.5:1 and every control outline, focus ring and filled control 3:1 against every
surface it can sit on. `AppTests/DesignContrastTests.swift` checks all of it on every test run; the numbers
below are the lowest ratio for each colour across the five surfaces.

| Colour | Need | Lowest on ground/panel/raised/field/selection: Light · Dark · Light HC · Dark HC |
|---|---|---|
| `ink` | 4.5:1 | 12.98 · 10.51 · 14.16 · 10.98 |
| `ink2` | 4.5:1 | 6.92 · 6.91 · 9.24 · 8.21 |
| `ink3` | 4.5:1 | 5.27 · 4.64 · 7.08 · 6.41 |
| `brassText` | 4.5:1 | 5.38 · 6.92 · 6.26 · 7.00 |
| `danger` | 4.5:1 | 5.04 · 5.32 · 6.08 · 5.91 |
| `ok` | 4.5:1 | 5.33 · 6.86 · 6.19 · 7.34 |
| `control` | 3:1 | 3.41 · 3.06 · 5.08 · 4.19 |
| `focus` | 3:1 | 4.86 · 5.88 · 5.85 · 6.55 |
| `brass` | 3:1 | 3.04 · 6.04 · 3.35 · 6.29 |
| `onBrass` on `brass` | 4.5:1 | 4.60 · 8.62 · 4.97 · 12.03 |
| `onDanger` on `danger` | 4.5:1 | 6.69 · 7.97 · 9.01 · 11.31 |

Door plate (always dark; Light/Dark are the same, then Increase Contrast):

| Colour | Need | Lowest on plate/plateRaised: normal · Increase Contrast |
|---|---|---|
| `plateInk` | 4.5:1 | 13.64 · 18.14 |
| `plateInk2` | 4.5:1 | 8.96 · 13.56 |
| `plateBrassText` | 4.5:1 | 8.98 · 11.56 |
| `plateDanger` | 4.5:1 | 6.90 · 9.76 |
| `plateControl` | 3:1 | 3.97 · 6.93 |
| `plateFocus` | 3:1 | 7.63 · 10.82 |
| `plateBrass` | 3:1 | 7.83 · 10.39 |
| `onPlateBrass` on `plateBrass` | 4.5:1 | 8.62 · 12.03 |

Owner decision needed later only if the brass should change: Light-mode brass (#A07828) is the darkest brass
that still carries near-black text at 4.5:1 *and* stands out 3:1 from the paper surfaces.

## Type

- **Archivo** (SIL OFL 1.1, bundled variable font, weight 100 to 900 and width 62 to 125). No other font.
- Titles use its wide widths, body text the normal width. Tabular figures for sizes and the recovery key.

| Style | Size | Weight | Width | Used for |
|---|---|---|---|---|
| `display` | 34 | 720 | 125 | The vault's name on the door plate |
| `title` | 22 | 680 | 122 | Sheet titles, empty-library headline |
| `heading` | 15 | 640 | 112 | The location in the strip, sections, "Vaults" |
| `body` / `bodyStrong` | 13 | 400 / 600 | 100 | Text, file names, button labels |
| `label` | 12 | 520 | 100 | Field labels, list columns, notices |
| `caption` | 11 | 460 | 100 | Secondary lines, column headers |
| `numeric` | 13 | 450 | 100 | Sizes (tabular) |
| `key` | 17 | 560 | 110 | The recovery key (tabular, tracked) |

Settings › Text size multiplies every size by 1, 1.15 or 1.3 (macOS has no Dynamic Type for custom fonts).
Sentence case everywhere. No em dashes in interface text.

## Space, shape, motion

- Spacing 2, 4, 8, 12, 16, 24, 32, 48. Radii: 5 for controls and rows, 8 for panels and tiles. Hairlines 1 pt.
- Control height 30, row height 30, strip 48 (level with the window buttons), sidebar 232.
- Motion: hover and press 0.12 s ease-out; the bolts 0.32 s ease-in-out; panels 0.2 s. Reduce Motion turns
  the bolts and onboarding slide off.

## Controls (`Controls.swift`)

| Control | Drawing |
|---|---|
| Primary button | Brass fill, near-black label (`onBrass`). One per screen. |
| Secondary button | Field fill, 1 pt `control` outline, ink label. |
| Quiet button | No fill until hover. |
| Destructive button | `danger` fill, `onDanger` label (Remove from List). Deleting files uses the system alert. |
| Plate buttons | Brass fill on the plate, or a `plateControl` outline. |
| Glyph button | 30 × 30, a glyph, hover fill; always a tooltip and a spoken label. |
| Text field | Field fill, `control` outline, 2 pt `focus` outline while editing. Password fields are secure fields. |
| Switch | 32 × 18 capsule: outlined field track with an ink knob (off), brass track with a dark knob (on), label on the left. |
| Check box | 16 pt square, brass with a drawn check when on. |
| Segmented | Field track with a `control` outline; the chosen segment is brass. |
| Choice list | Radio rows: an outlined ring, a thick brass ring when chosen. |
| Progress | A 4 pt brass bar on a `rule` track, always measured, with words and a rate. |
| Notice | Glyph plus text in the tone's colour (error, warning, ok, info). |
| Sheet | `SheetFrame`: wide-type title, short subtitle, content, a hairline, buttons on the right. Return confirms, Esc cancels. |

The focus ring is drawn by each control from `@Environment(\.isFocused)`; turn on Keyboard navigation in
System Settings to tab through every control.

## Glyphs (`Glyphs.swift`)

35 glyphs on a 16-unit grid with one 1.5-unit stroke, square ends and mitred corners (vault, folder, new folder,
file, link, lock, open lock, plus, search, list, grid, chevrons, enclosing folder, trash, rename, move, eye,
open in app, shield, key, fingerprint, warning, check, close, add files, export, settings, more, print, copy,
refresh, disk). A unit test checks every glyph stays on the grid. The onboarding window is MaclovingKit's
template, whose item rows take SF Symbol names; Strongroom's own page there uses Strongroom's glyphs.

## Surfaces

- **Main window**: the vault list on the left (`panel`), the selected vault on the right: the door plate when
  locked, the browser when open. Hidden title bar; the window buttons sit over the vault list.
- **Browser**: a 48 pt strip (back, forward, location, search, list or icons, new folder, Add Files, Lock; in
  narrow windows Add Files and Lock become glyph buttons), banners for messages and resumable imports, the list
  (Name, Kind, Size, Modified; Kind and Modified hide below 640 pt) or icon tiles, and a status bar with counts,
  selection size, open working copies and job progress with Cancel.
- **States**: loading, empty folder, empty vault, empty search, failed folder (with Try Again and Check
  Integrity), damaged names (banner), not connected / needs permission / not a vault (on the plate, with
  Locate, Remove from List and Try Again), wrong password, Touch ID unavailable (with the reason).
- **Settings**: the app's look, one column of sections: Locking, After adding files, Text size, the selected
  vault (Touch ID, password, recovery key, integrity), Help.
- **Sheets**: New Vault, Recovery key (shown once), Show Recovery Key, Change Password, Use the Recovery Key,
  Move To, Remove from List, Move originals to the Trash, Check Integrity.
- **System-drawn on purpose**: the menu bar and context menus, alerts (delete confirmation), open and save
  panels, tooltips, the print panel, Quick Look, the Touch ID prompt, the shared About window and Sparkle's
  update windows.

## Accessibility

Custom controls keep native roles (buttons, toggles with values, text fields), have spoken labels, and show
state by shape as well as colour (selection bar or outline, filled switch, checked box, words beside status
glyphs). Increase Contrast has its own value for every colour role. Every surface works with the keyboard:
arrows move the selection, Return opens, Space shows Quick Look, ⌘⌫ deletes, Esc clears or cancels.
