# 0081. System font and default sizes

Date: 2026-12-04
Status: Accepted. Supersedes the SF Mono and the footnote headings of 0080, Reset shown only with changes (0080, #432), the hidden switch of #450, and on the Mac the folding cards of 0034. On the Mac, its always-shown Reset and switches are superseded by 0090. On iPad, its folding, switches, Reset and Info card are superseded by [0098](0098-inspector-tabs.md).

## Context
Decision 0080 set SF Mono across the app and made group headings `.footnote` in `.secondary`. In use, the monospaced text read as a costume rather than a Mac or iPhone app, and the headings, small controls and tile names were too small beside the photo (#473).

## Decision
- **System font.** No `fontDesign` and no `UIAppearance` font overrides. Every label, bar title and segmented control uses the system font, as the system draws it.
- **Headings.** Group headings, a card's title and the headings inside a card, are `.headline` in the primary color, the size of the system's section headers. `groupHeading()` in `GroupedStyle.swift` still sets them in one place.
- **Default control sizes.** Inspector sliders, card switches, Reset, Auto, the lens switches and Show Overlay use the default control size. Small and mini sizes stay only where width forces them, such as the Curve card's channel segments, and for spinners.
- **Tile names.** Names under photos, folders and looks use `Font.tileName`: `.callout` on the Mac, the size of the Finder's icon names, and `.footnote` on iPad and iPhone.
- **No folding on the Mac.** Inspector cards have no disclosure arrow and are always open; the inspector scrolls instead. Transform shows Aspect, Scale and Offset with its other sliders. iPad keeps folding cards, where the inspector is narrower and touch scrolling is slower. A card that is switched off still shows only its title line. Cards at their defaults, which start closed on iPad and open with their arrow, start open on the Mac, since a card at its defaults has a dimmed switch and without an arrow there would be no way to open it.
- **No light rim while a photo opens.** A thumbnail is scaled to a size in part pixels, which left its outer two rows partly transparent or lighter than the rest. Saved as JPEG, which has no alpha, they showed as a light rim, most of all when the thumbnail is enlarged on the canvas while the photo's render is made. Thumbnails now keep only the whole pixels two inside their edges, made fully opaque (`RAWRenderer.opaqueRect(of:)`), and the thumbnail cache's key changed so old thumbnails are made again. The canvas also repeats the photo's edge pixels before scaling it to the view, so smooth scaling doesn't blend the edge with the clear space around it.
- **Reset and switches always show.** Every card's Reset and switch are always there and are dimmed, as disabled controls, while the card has nothing to reset or turn off. Controls that came and went made it unclear why a card had them one moment and not the next.
- **Info is a panel in Edit on the Mac.** The Info card leaves the inspector. An Info button (`info.circle`) beside History in the toolbar, View › Show Info and ⌘I open the photo's info as a panel in the leading column, where History opens; the two share the column, so opening one closes the other. iPad keeps the Info card.
- **No read-only lens rows.** Lens & Transform no longer shows the lens's name or "None for this photo" where a file has no profile. Neither can be changed; the lens's name is in Info.
- Kept from 0080: titles above the cards and space rather than lines between groups.

## Consequences
- The inspector is taller, the Mac's most of all with every card open, so it needs more scrolling.
- Long film names in the Looks grid shrink slightly to fit two lines more often.
