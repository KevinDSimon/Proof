# 0077. A simpler inspector

Date: 2026-12-04
Status: Accepted; hiding Color or Black & White with a film is superseded by [0079](0079-one-black-and-white-control.md)

## Context
After the Looks card (decision 0076), the inspector still showed every fine-tuning slider. Effects alone had about 13 controls without a film: Vignette's four, Grain's three, Halation's two, Diffusion's two and Bloom's two. Proof is a personal tool, and its owner asked for a cleaner interface built from the controls that matter, with the rest added back if they're missed. A More button in each card was considered and left out: Apple's guidelines say to use "no more than one disclosure button in a single view" (`disclosure-controls.md`), and six of them would add as much as they hide.

## Decision
- These controls are offered only for an edit that already sets them, so that edit can still change or reset them: Grain Roughness, Halation Size, Vignette Midpoint and Roundness, Bloom (Amount and Size), and Noise Reduction's Detail (`EditRecipe.offersGrainRoughness` and the rest). Their defaults suit most photos. Bloom is covered by the diffusion filters (decision 0073).
- Color or Black & White in Basic is offered only without a film, or when already on. A black-and-white stock has its own filters (decision 0074), and a color film turned black and white grades twice. Vibrance and Saturation stay.
- Basic has one Auto, on the Tone row; the Auto Exposure switch is gone. With a film chosen, Auto meters Exposure for the film (decision 0068), with the metering last chosen or Center-weighted, and leaves Contrast, Highlights, Shadows, Whites and Blacks to the film's own curve. Without a film it sets the six Tone sliders as before. While Auto's metered Exposure stands, the Metering menu shows below Exposure to meter another way; moving Exposure hides it, as it turned the switch off. Choosing the first film for a photo still meters it. The iPhone's Auto in Light does the same.
- Amended 2026-12-04 (#458): Auto and the Metering menu are one control. With a film chosen and on, Auto is a menu of the five patterns, and choosing one meters Exposure that way; the pattern Auto's Exposure was metered with is checked while that Exposure stands. Without a film it stays a button. Nothing appears under Exposure after Auto, except Camera's reason when it can't match. The iPhone's Auto in Light is the same menu.
- Amended 2026-12-04 (#464): with a film, Auto also sets Contrast, Highlights, Shadows, Whites and Blacks, by the rules it uses without a film, for the photo at the Exposure it metered, decoded as the film takes it. Leaving them at 0 read as Auto doing almost nothing. Choosing a pattern from the Auto menu does the same. Choosing the first film for a photo still meters only Exposure, so picking a film doesn't move the other sliders.
- The black, midtone and white handles under the Curve show only for an edit that already sets them (`offersLevels`): curve points do the same job.
- The film and LUT card is titled Looks.
- Lens Corrections and Transform are one card, Lens & Transform. The recipe keeps both groups, so the card's switch turns both on or off as one undo step, and Reset resets both. An edit saved with only one off shows the card off; switching it on turns both on.
- Selective Color, Detail, Lens & Transform and Effects start folded (`FoldedCards.initial`). The folds are kept under a new key, so they start over once.
- The iPhone's Detail and Effects sheets follow the same rules. Their Reset still covers every slider.
- White Balance and Basic stay two cards, with Texture, Clarity and Dehaze in Basic. A card's switch is saved with each edit as the group it turns off, so moving sliders between cards would change how saved edits with a card switched off render.
- Nothing about rendering changes: a slider that isn't offered keeps its saved value, and a new edit uses the default. `processVersion` stays the same.

## Consequences
- Effects shows six controls for a new edit, or five with a film that forms its own grain and halation. The inspector opens with four cards unfolded below the Looks card.
- A control left out can be offered again by removing its rule; the recipe and the renderer still have it.
