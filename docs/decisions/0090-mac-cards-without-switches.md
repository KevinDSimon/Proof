# 0090. Mac inspector cards without switches or Reset

Date: 2026-12-09
Status: Accepted. Supersedes, on the Mac, "Reset and switches always show" in 0081 and the card switches of 0015 and 0046. iPad kept them until [0098](0098-inspector-tabs.md).

## Context
Every adjustment card on the Mac had an on/off switch and a Reset button beside its title (decision 0081). Down the inspector that made a column of switches and buttons beside the photo, dimmed on most cards, for things the inspector already offers another way: a slider resets with a double-click, and Photo › Revert to Original or Undo puts the photo back. The iPhone already has neither (decision 0089). The owner wants a simpler inspector (#535).

## Decision
- **No switch or Reset on the Mac's adjustment cards.** White Balance, Basic, Curve, Selective Color, Detail, Lens & Transform, Effects, Looks and a mask's Adjustments card show only their title. `InspectorCard` reads `showsCardControls`, which the Mac's adjustments set to false.
- **Resetting.** A double-click on a slider or its name resets it, as before. The Looks grid's None removes the film. Revert to Original and Undo cover the whole photo.
- **Edits saved with a card off.** They render as saved. The card shows its controls, and the first change to that card's settings switches it back on in the same undo step (`EditRecipe.switchedOffGroupsChanged(from:)`, applied in `Library.changeEdit`). This holds on every device, so the iPhone's sheets get it the same way.
- **Kept.** Crop, Spot Removal and Masking keep their Reset, which has no slider to double-click: it sets the crop back or clears every spot or mask. The Range Mask switch stays, since it adds or removes the range mask. iPad keeps its switches, Reset and folding cards.
- The recipe format is unchanged: `switchedOff` is still read, written and copied by Copy Settings.

## Consequences
- The Mac can no longer compare a card on and off. Show Original and the History panel remain for seeing what an edit does.
- A card's adjustments can only be cleared one slider at a time, or with Revert to Original for the whole photo.
