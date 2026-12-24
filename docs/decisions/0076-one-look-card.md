# 0076. One Looks card

Date: 2026-12-04
Status: Accepted. Its one scrolling inspector is superseded by [0098](0098-inspector-tabs.md), which puts Looks in a tab.

## Context
Decision 0067 split the Mac and iPad inspector into Film and Fine-tune segments (#402). In use, the split put controls in the wrong places. Exposure was in both segments. The film's Grain and Halation were in Film, while the Effects card's Grain and Halation were in Fine-tune, and which one applied depended on whether a film was chosen. Auto exposure, a light control, sat with the film. The person's own LUTs were halfway down Fine-tune, although a film and a LUT are the same kind of choice: a starting look. A LUT on top of a film simulation grades the photo twice.

## Decision
- The inspector has no segments. Below the Histogram and Info, the Looks card comes first, then White Balance, Basic, Curve, Color, Detail, Lens Corrections, Transform and Effects.
- At the top of the Looks card, a segmented control shows **Simulations** or **LUTs** (`LookSource`). Simulations is the film picker from decision 0067: the stock groups and the shown group's previews, None first, and the color filters for a black-and-white stock. LUTs is the Looks section without its card: the folder pop-up, the previews, and Strength. The card opens on LUTs for a photo with a look and on Simulations otherwise, chosen once the photo's edit is read, so a choice in the card doesn't switch halves.
- A photo has a film or a look, not both. Choosing a stock removes the look, and choosing a LUT removes the film (`EditRecipe.chooseFilm(_:)`, `chooseLook(_:)`). None removes the film and leaves a look. Leaving a film for a LUT or None turns off an Auto exposure metered for it and puts Exposure back to 0, since that Exposure was set for the film's flat decode and would brighten or darken the photo without it; an Exposure the person set stays. This is a rule of the edit, so the iPhone's Film and Looks sheets follow it too. An edit saved with both renders as before and shows each in its half until one is chosen.
- The card is titled Looks, as the Mac's LUT card was. The card's switch shows once the shown half has a choice and switches that choice off. Reset removes the film and the look, with the same rule for Exposure.
- Exposure and Auto exposure are in Basic only. The film's Grain and Halation are in the Effects card only: while the film forms its own, Effects shows the film's Amount, 0–100% of the stock's own, where it shows its own sliders. The Effects card's Reset puts these back to 100%. The film's amounts belong to the film, so the Effects card's switch doesn't turn them off; the Looks card's does.
- The recipe and rendering don't change, so `processVersion` stays the same.
- The iPhone keeps its Film sheet and Fine-tune menu (decision 0067). `InspectorSegment` stays for where iPhone editing opens.
- Amended 2026-12-04 (#457): on iPhone both halves of the Looks sheet are rows under headings that scroll sideways: a row for each film group, and one for each LUT folder in place of the folder pop-up. The pop-up goes. A "•••" menu beside Close in the sheet's top bar, on both halves, has Add Looks and Show in Files. On iPad and iPhone the LUT library moved from Application Support to Proof's Documents, which Files shows under On My iPhone › Proof, so looks and folders are renamed and removed there; the iPhone sheet has no rename or remove of its own. The iPad's pop-up also has Show in Files. The Mac and iPad keep the card's group control and grids.
- Amended 2026-12-04 (#456): each preview shows the photo as choosing it would leave it. A stock's preview leaves out the LUT and None's keeps it; the LUT previews leave out the film and an Exposure Auto metered for it.
- Amended 2026-12-04 (#454): the iPhone follows the Mac. The bottom toolbar's Film button is Looks, and its sheet has the same Simulations and LUTs, opening on LUTs for a photo with a LUT. Looks leaves Fine-tune, which holds Light, Color and Finish. The sheet has no sliders: Exposure is under Light, Temperature under Color and the film's grain under Finish, each in one place. Its Reset removes the film and the LUT, as the card's does. Editing opens on Looks for a photo with a film or a LUT, as well as one with no edits. Light's Tone shows the Metering menu under Exposure, as Basic does.

## Consequences
- Each control is in one place on the Mac and iPad, and the films and LUTs are side by side.
- Decision 0067's rules for the Mac and iPad segments, the Film card and the place of Looks below the color cards no longer apply.
- Amended 2026-12-04 (#462): Fine-tune is gone from the iPhone's bottom toolbar. Light, Color and Finish are buttons of their own beside Looks and Crop, so each sheet is one tap away.
- Amended 2026-12-04 (#467): LUTs leave the interface, so the Looks card and the iPhone's Looks sheet show films only. An edit saved with a LUT keeps it, with its name, Strength and Remove. See decision 0078.
