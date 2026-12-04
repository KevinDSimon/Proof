# 0081. System font and default sizes

Date: 2026-12-04
Status: Accepted. Supersedes the SF Mono and the footnote headings of 0080, and on the Mac the folding cards of 0034.

## Context
Decision 0080 set SF Mono across the app and made group headings `.footnote` in `.secondary`. In use, the monospaced text read as a costume rather than a Mac or iPhone app, and the headings, small controls and tile names were too small beside the photo (#473).

## Decision
- **System font.** No `fontDesign` and no `UIAppearance` font overrides. Every label, bar title and segmented control uses the system font, as the system draws it.
- **Headings.** Group headings, a card's title and the headings inside a card, are `.headline` in the primary color, the size of the system's section headers. `groupHeading()` in `GroupedStyle.swift` still sets them in one place.
- **Default control sizes.** Inspector sliders, card switches, Reset, Auto, the lens switches and Show Overlay use the default control size. Small and mini sizes stay only where width forces them, such as the Curve card's channel segments, and for spinners.
- **Tile names.** Names under photos, folders and looks use `Font.tileName`: `.callout` on the Mac, the size of the Finder's icon names, and `.footnote` on iPad and iPhone.
- **No folding on the Mac.** Inspector cards have no disclosure arrow and are always open; the inspector scrolls instead. Transform shows Aspect, Scale and Offset with its other sliders. The Info card in Edit has no arrow either and shows only while View › Show Info (⌘I) is on, since it is long and only sometimes wanted. iPad keeps folding cards, where the inspector is narrower and touch scrolling is slower. A card that is switched off still shows only its title line.
- Kept from 0080: titles above the cards, space rather than lines between groups, and Reset only on cards with changes.

## Consequences
- The inspector is taller, the Mac's most of all with every card open, so it needs more scrolling.
- Long film names in the Looks grid shrink slightly to fit two lines more often.
