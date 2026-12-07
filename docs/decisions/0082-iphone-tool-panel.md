# 0082. iPhone tool panel

Date: 2026-12-04
Status: Accepted. Supersedes the bottom toolbar of tool buttons and the tool sheets in 0054, 0067 and #462, and the landscape sheet handling in #321. The tab bar, Show Tools and the place of Crop and Film Character are superseded by 0089.

## Context
On iPhone, Looks, Light, Color, Finish and Crop were five buttons in the bottom toolbar, and each tool presented a sheet with a close button. Moving between tools meant closing one sheet and opening another, and the sheet was a modal presentation that held the phone in portrait and needed extra handling to turn to landscape. The owner wants the layout of Find My in iOS 27: a tab bar for the tools with a panel above it that stays on screen, without forcing a modal presentation (#475).

## Decision
- **A tab bar for the tools.** Looks, Light, Color and Finish are a native `TabView` tab bar at the bottom of the editor, tinted white so the selected tab doesn't take the highlight color (decision 0041).
- **A panel, not a sheet.** The chosen tool's controls sit in `PhoneToolPanel` above the tab bar, which is laid out below the photo rather than presented. It stays up, can't be swiped away and has no close button. It floats 8 points in from the screen's sides and bottom, its corners following the screen's, as Find My's sheet does at its lower heights. The photo sits whole above it, as panels sit beside the photo (CLAUDE.md, Interface).
- **Two heights, or hidden.** The panel takes half of the space below the bar or three quarters, with the photo in the rest. A tap on the grabber steps from half to three quarters to hidden, as a sheet's grabber steps through its heights; dragging moves between the heights, and dragging down from half hides the panel and its tab bar. Show Tools, a single button in the bottom toolbar where the tab bar was, brings it back at half on the same tab. A compact height with one slider, and before that a height showing only the tab bar, were tried and left out: they showed too little to work with and read as an odd strip rather than as Find My's sheet.
- **Room for the controls.** The grabber sits over the controls rather than above them, so they scroll up to the panel's top edge under the soft fade. The tab bar shrinks to the chosen tab's button while the controls scroll down and comes back as they scroll up, as in Music.
- **The tool's bar.** Each tool has a bar laid out as an inline navigation bar: the tool's name in the middle, and Auto and Reset on the right as glass buttons. It is a `safeAreaBar`, so the scroll view keeps its height clear and the controls start below it, then scroll under it and fade out softly (decision 0060). A `NavigationStack` in each tab, which would give a system navigation bar, can't be used: a stack inside the editor's own navigation stack stops the app when the editor opens. The tab bar keeps its own space clear at the bottom, so the last control scrolls up above it. Each tool keeps its segment as the tabs change.
- **Crop and Share in the navigation bar.** The bar is Back, the photo's name, Crop and More, each its own button. Share moves into More. Crop keeps its layout from #287: the panel hides, Straighten sits under the photo, and Rotate, Flip, Aspect Ratio, Perspective and Reset are in the bottom toolbar.
- **Landscape.** With no sheet holding the phone in portrait, turning it hides the panel and turning back shows it as it was.

## Consequences
- The photo has less room at the same height than it had under a sheet, since the tab bar sits under the controls. Hiding the panel, or turning to landscape, gives it the screen.
- Curve no longer raises the panel. At half the screen its graph's bottom starts under the tab bar and has to be scrolled into view; at three quarters it shows whole.
- Spot Removal and Masks each have their own panel in the tool panel's place since #288, so no tool opens a sheet over the photo.
- iPad keeps `PhotoView` and its inspector.
