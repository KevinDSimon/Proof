# 0078. The Looks card offers films only

Date: 2026-12-04
Status: Accepted

## Context
Since decision 0076 the Looks card had two halves, Simulations and LUTs, and a photo could have a film or a LUT, not both. The 21 film simulations do the job of a LUT and more: exposure shapes the look, and each stock brings its own grain and halation. The LUTs half was a second way to make the same choice, with its own import, folders, previews, rename and remove. In line with decision 0077, which cut controls the owner didn't need, the owner decided LUTs add clutter to a personal tool.

## Decision
- The Looks card on the Mac and iPad shows the film picker directly, with no Simulations | LUTs control. The iPhone's Looks sheet shows the stocks only, without the LUT rows. Each film group is a heading over a grid of tiles, four across or three at the accessibility text sizes, in place of #457's rows that scrolled sideways: every stock shows without a sideways scroll, which VoiceOver and Switch Control reach more easily.
- Every way to add or manage LUTs is gone: the Mac's Add Looks… Open panel, the drop target, Reveal in Finder, and Photo › Next Look and Previous Look; and on iPad and iPhone the Files picker, rename and remove, Show in Files, and the Looks sheet's "•••" menu with Add Looks. Files no longer shows Proof's Documents folder (`UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace` are removed), so the LUT library isn't managed there either. The library stays in Documents/LUTs on iPad and iPhone, where #457 moved it, so edits saved with a LUT still find it.
- An edit saved with a LUT keeps it and renders as before. Its Looks card and Looks sheet show the LUT's name, Remove LUT and Strength above the films (`SavedLUTControls`, shown while `EditRecipe.offersLook` is true), the same rule decision 0077 uses for controls that are no longer offered. A missing LUT is still named as missing. Once removed, the LUT can't be chosen again. Choosing a film still removes it (`EditRecipe.chooseFilm(_:)`).
- Copy Settings' Look item still copies a LUT from an edit that has one.
- The recipe, rendering and `processVersion` don't change. `CubeLUT`, `PreparedLUT`, `LUTLibrary` with its import, `LookPreviewRecord`, `EditRecipe.chooseLook(_:)` and the LUT stage stay in `ProofKit`.
- Proof never deletes the LUT files already in its library.

## Consequences
- Looks that aren't film, such as the Redlamp Base looks, and LUTs made in other apps can't be used on new edits.
- To bring LUTs back: restore the LUTs half of the Looks card and the iPhone sheet, the `LookSection` view and `LooksMenu`, the `LookBrowser` previews and import, and the two Info.plist keys, from the commit before #467, and drop `offersLook`. The engine needs no change.
