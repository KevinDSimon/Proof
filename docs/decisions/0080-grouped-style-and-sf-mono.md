# 0080. Grouped style and SF Mono

Date: 2026-12-04
Status: Accepted; SF Mono and the footnote headings superseded by 0081. Supersedes the title inside the card and the headline titles in 0015, the headline headings and lines between groups in 0054, and the dimmed Reset in 0015 and #335.

## Context
The iPhone and iPad sheets and the Mac inspector were dense. Group headings were `.headline` in the primary color, as heavy as the controls under them, groups were 14 points apart with a line between them, and every card showed a Reset button, dimmed when there was nothing to reset, so a column of folded cards repeated nine gray buttons beside the photo. The owner wants Apple's default grouped style, as in Settings, and SF Mono across the whole app (#470, with #408 and #432 folded in). #397 had planned SF Mono for the film screens, but nothing in the code set it.

## Decision
- **Headings.** Every group heading, a card's title on the Mac and iPad, a group in an iPhone sheet, the headings inside a card (Tone, Presence and the rest), the Looks sheet's groups and the Info sections, is `.footnote` in `.secondary`, with the header trait. One modifier sets it, `groupHeading()` in `GroupedStyle.swift`.
- **Titles outside the cards.** A card's title sits just above the card, lined up with the controls inside it, as a grouped list's section headers are. The disclosure arrow follows the title, and Reset and the switch sit across from it on the same line. A folded or switched-off card shows only that line. The Info card in Edit folds the same way.
- **Space, not lines.** Groups are 28 points apart, a heading 8 points above its group, and rows and sliders inside a group 18 points apart. The lines between an iPhone sheet's groups are gone. The iPhone sheets' margins are 24 points at the sides and 20 below the bar. The values live in `GroupedStyle` so the Mac, iPad and iPhone share them.
- **Controls.** Slider names, values, switches and menus keep the body size, so they read above their headings. Nothing gets a fixed point size, so Dynamic Type still scales every size.
- **Reset only with changes.** A card's Reset shows only while the card has changes. It keeps its place while hidden, so the switch doesn't move when it appears, and VoiceOver skips it while hidden. Its accessibility label is still "Reset" and the card's name.
- **SF Mono.** `.fontDesign(.monospaced)` is set once at the root of the Mac window and the iOS window group, so every SwiftUI label, value, heading, sheet and the sidebar use it. On iOS, bar titles, large titles and segmented controls are drawn by UIKit, which `fontDesign` doesn't reach, so the app sets them to the monospaced system font through `UIAppearance` at launch, sized for their text styles at the text size Proof opened with. Menus, alerts, pop-up buttons and segmented controls that AppKit draws on the Mac, and alerts and menus on iOS, keep the system font. SF Symbols stay the icons.
- **Numbers.** Monospaced digits keep slider values, Info rows and the histogram's readout from shifting as they change.

## Consequences
- The photo has fewer repeated controls beside it, and headings no longer compete with the controls under them.
- Monospaced text runs wider. Long film names in the Looks grid shrink a little to fit two lines, as they did before at large sizes, and card titles keep one line beside Reset and the switch. At the accessibility sizes the title takes its own line above Reset and the switch, as before.
- The inspector is taller for the added space, so a little more scrolling is needed on the Mac and iPad.
- Text UIKit draws picks up a change of text size only when Proof next opens.
