# 0098. Inspector tabs

Date: 2026-12-24
Status: Accepted. Supersedes the card order of 0034 and its folding cards on iPad, the single scrolling inspector of 0076, "iPad keeps folding" and the Info card on iPad in 0081, and "iPad keeps them" in 0090. On iPad in compact width it replaces the inspector sheet of 0048 (#228) with the iPhone's editor of 0054.

## Context
The adjustments inspector on the Mac and iPad was one long column of cards (#605). Reaching Effects meant scrolling past everything else, and the histogram scrolled away as soon as a slider further down was used. The iPhone already sorts the same adjustments into a few tools, with Transform inside Crop.

A narrow iPad window showed that inspector in a sheet, while an iPhone of the same width had its own editor. The two looked and worked differently for no reason a person could see. The sheet also stayed behind, empty, over the photo when a window was made narrow with a photo open.

## Decision
- **Five tabs.** Looks, Light, Color, Detail and Effects, in a segmented control. Light has Tone and Curve; Color has Profile, White Balance, Color, Presence and Selective Color; Detail has Sharpening and Noise and Lens Corrections. Each adjustment is in one tab. The tabs open on Looks the first time, then on the one used last.
- **Icons, not names.** The tabs use the iPhone tools' symbols, so one symbol means the same thing on every device. Detail takes Finish's, and Effects, which has no tool of its own on iPhone, has dots like film grain. VoiceOver reads each tab's name, and the pointer shows it on the Mac.
- **No mark on changed tabs.** Issue #605 planned a dot on each tab with changes. The owner tried it and found it unnecessary.
- **The histogram and tabs stay in place** while the controls under them scroll. In a panel less than 360 points tall the histogram is left out, so the controls have room.
- **Keys.** L, T, K, D and E show the tabs and are listed in the View menu. They do nothing while typing or while Crop, Spot Removal or Masks is open.
- **Transform is in the crop tool**, under the Crop card, as on iPhone. Cancel restores the Transform from when the tool opened. While guides are drawn, they take the crop rectangle's place.
- **iPad follows the Mac.** Its cards lose their switches, Reset and folding. An edit saved with a group switched off still renders as saved, and the first change to that group switches it back on. Info is a toolbar button beside History.
- **A narrow iPad window has the iPhone's editor.** The photo stays open as the window is resized, and so do Crop, Spot Removal and Masks. Guides, the level line and the eyedropper end, since the two editors don't share controls for them.
- **The iPad's panel is a plain column**, 380 points wide, rather than `.inspector`. The system turns `.inspector` into a sheet as the window narrows, and that sheet stayed on screen after the iPhone's editor had taken over.
- **Share is in More** in the iPhone's editor, so the photo's name has room.

## Consequences
- Every control is one tab and a short scroll away, and the histogram is in view while any slider moves.
- Comparing sliders in two tabs, such as Exposure and Vignette, takes a switch between them.
- The iPad's panel can no longer be made wider or narrower by dragging its edge.
- A new adjustment is given a tab in `InspectorTab`, and a test checks that each control is in exactly one.
- Saved edits render as before, and `processVersion` is unchanged.
