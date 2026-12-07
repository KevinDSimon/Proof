# 0089. iPhone tools in a glass group

Date: 2026-12-07
Status: Accepted. Supersedes the tab bar, Show Tools and the place of Crop and Film Character in 0082, and its panel's bar and segments. The rest of 0082 stands.

## Context
0082 made Looks, Light, Color and Finish a tab bar, as in Find My. Find My's tabs move between places in the app, while these are tools that act on one photo, and Apple's guidelines keep tab bars for navigation and give actions on the current view to toolbars. The tab bar also went away with the panel, which a tab bar shouldn't, and needed a Show Tools button to bring it back (#509).

## Decision
- **One glass group.** Looks, Light, Color, Finish and Crop are items of one `ToolbarItemGroup` in the bottom toolbar, as in Photos, showing icons only. The first four are toggles; the one whose panel shows is filled white, not the highlight color (decision 0041).
- **Hiding the panel.** Tapping the selected tool puts the panel away and the group stays, with nothing selected. Tapping any tool brings the panel back. The grabber still resizes and hides it. Show Tools is removed.
- **No bar in the panel.** There is no title, hide button or Reset above the controls: the filled icon names the tool, and the space goes to the controls. A double-tap resets a slider, and More has Undo and Reset for the photo.
- **Finish's icon** is `triangle.lefthalf.filled`, the usual photo symbol for sharpness. Its dotted circle looked like the Radial mask's dashed circle in the same group, and `sparkles` read as an AI feature.
- **Crop.** Crop is a button in the group rather than in Finish's bar, since it opens a mode of the canvas, whose own controls take the group's place.
- **Film Character** opens from the film itself. The chosen film's tile is dimmed with an adjust mark, and tapping it again shows the slider in a popover, below the tile where there is room, so the photo stays clear. A slider fixed above the looks took room from the previews, and one in Finish was far from the choice it belongs to. Films without a Character show no mark. VoiceOver says what a second tap does.
- **Masks** has the same group for its tabs: Brush or Radial where the mask has one, then Light, Color and Finish. With no mask selected there is no group, and Show Mask Controls brings back a hidden panel.
- **Panel placement.** The panel sits above the toolbar instead of reaching the bottom of the screen.
- **One list per tool, with no segments.** Light has its tone sliders then the curve, Color its basics then Selective Color, and Finish its detail then effects. The curve's graph takes only drags on its points (#504), so a swipe over it scrolls.
- **Auto** is a wand in its own glass button at the toolbar's leading edge, with the tools grouped on the trailing side. It acts on the photo at once rather than opening a tool, so it is not part of the group, and it is in reach with any tool open or the panel hidden. With a film on, it opens the metering patterns. Masks has no Auto.
- **More has no Compare.** Touching and holding the photo already shows the original, and VoiceOver has Show Original as an action on the photo.
- **Spacing** is set by eye for iPhone only. A slider's frame has empty space under its thumb, so rows are 14 points apart and a heading 16 points above its group, which look about the same, and groups are 32 apart. The Mac and iPad are unchanged.
- **Looks** shows three tiles across, two at the accessibility text sizes, in place of four and three, so long stock names such as Kodak Ektachrome 100 read whole.
- **Effects' size and shape sliders wait for their amount.** Grain Size, Vignette Feather and the like appear once the effect is above zero.
- **Sliders keep two lines.** One-line sliders were tried to fit more; the shorter tracks were worse to use.

## Consequences
- The tools have no visible names. VoiceOver reads each icon's name.
- A whole tool or the curve can't be reset on its own. Curve points are removed one at a time, or the photo is reset or undone.
- Controls further down a list, such as the curve, Selective Color and the effects, take scrolling to reach.
- The group doesn't shrink as the controls scroll, as the tab bar did.
- A tool starts at the top each time it is chosen, except Looks, which opens scrolled to the chosen film.
- No smaller panel height was added. A horizontal photo is already as wide as the screen at half height.
