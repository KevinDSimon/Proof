# 0082. iPhone tool panel

Date: 2026-12-04
Status: Accepted. Supersedes the bottom toolbar of tool buttons and the tool sheets in 0054, 0067 and #462, and the landscape sheet handling in #321.

## Context
On iPhone, Looks, Light, Color, Finish and Crop were five buttons in the bottom toolbar, and each tool presented a sheet with a close button. Moving between tools meant closing one sheet and opening another, and the sheet was a modal presentation that held the phone in portrait and needed extra handling to turn to landscape. The owner wants the layout of Find My in iOS 27: a tab bar for the tools with a panel above it that stays on screen, without forcing a modal presentation (#475).

## Decision
- **A tab bar for the tools.** Looks, Light, Color and Finish are a native `TabView` tab bar at the bottom of the editor, tinted white so the selected tab doesn't take the highlight color (decision 0041).
- **A panel, not a sheet.** The chosen tool's controls sit in `PhoneToolPanel` above the tab bar, which is laid out below the photo rather than presented. It stays up, can't be swiped away and has no close button. It floats 8 points in from the screen's sides and bottom, its corners following the screen's, as Find My's sheet does at its lower heights. The photo sits whole above it, as panels sit beside the photo (CLAUDE.md, Interface).
- **Two heights, and hidden.** Compact (the tool's title row, segments and one slider) and about half the screen. Dragging the grabber or the title row moves between them, and Curve still raises it to the taller height. Dragging it well below compact hides the panel and tab bar, and Show Tools, a single button in the bottom toolbar where the tab bar was, brings it back on the same tab. A height showing only the tab bar was tried and left out: the panel then read as an odd strip rather than as Find My's sheet. Hiding it all gives the photo the screen instead, and the bottom toolbar keeps the way back in the same place.
- **The tool's title row.** Each tool shows its name with Auto and Reset as glass buttons across from it, as Find My's sheet shows its title and buttons. The controls scroll under it and fade out softly, as under a navigation bar (decision 0060). Each tool keeps its segment as the tabs change.
- **Crop and Share in the navigation bar.** The bar is Back, the photo's name, Crop and More, each its own button. Share moves into More. Crop keeps its layout from #287: the panel hides, Straighten sits under the photo, and Rotate, Flip, Aspect Ratio, Perspective and Reset are in the bottom toolbar.
- **Landscape.** With no sheet holding the phone in portrait, turning it hides the panel and turning back shows it as it was.

## Consequences
- The photo has less room at the same height than it had under a sheet, since the tab bar sits under the controls. Hiding the panel, or turning to landscape, gives it the screen.
- Spot Removal and Masks, which have no button on iPhone until #288, still open their sheets.
- iPad keeps `PhotoView` and its inspector.
