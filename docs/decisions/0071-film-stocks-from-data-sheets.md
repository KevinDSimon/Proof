# 0071. Film stocks from data sheets

Date: 2026-12-02
Status: Accepted

## Context
Issue #401: Proof's stocks come from spektrafilm, Negs and Fotufilm. A stock none of them has can only be made from the manufacturer's data sheet, by digitizing its curves and processing them as spektrafilm's creator does. spektrafilm's current creator is private, and its last public version writes profiles that need rescaling. Negs has written the method up and prepared Kodak Tri-X 400 and Ilford Multigrade RC Deluxe this way, with a black-and-white script of its own.

## Decision
- The method is documented in `docs/adding-film-stocks.md`, for Proof's bake.
- `scripts/film-datasheet.py` makes a profile from digitized CSVs and a `recipe.json` per stock in `scripts/film-sources/<stock>/`. It starts with black-and-white negative film, which has one layer and needs no dye reconstruction. The color negative part is #416.
- It writes the profile format that spektrafilm's experimental branch (28bf883) and Negs read for black-and-white stocks, the one Proof bakes them from (decision 0070), so a stock it makes is baked the same way.
- It follows Negs' black-and-white preparation: a sum of normal CDFs fitted to the digitized points and a continuation past them, exposure zero at density 0.75 over base, and the sensitivity scaled so an 18.4% gray under the reference illuminant exposes the film by 1. Proof writes its own script rather than vendoring Negs' so that it reads any stock's folder, needs no plotting libraries, and takes spektrafilm's data folder from the bake's checkout.
- Its check, `--compare`, compares a profile with another and prints a gray ramp through a paper. It passes within 0.02 density over the measured exposures, 0.001 of the midgray exposure, and 1 L\* on the ramp.
- The digitized points are committed with the coordinates they were read from; the data sheet PDFs are not. A profile made this way is licensed CC BY-SA 4.0 and names its data sheet by URL and SHA-256.
- The calibration stock is Tri-X 400, which Proof ships from Negs' profile (#391): the tool re-derives it from Negs' digitized points.

## Consequences
- The calibration run reproduces Negs' Tri-X 400 within 0.0032 density and 0.27 L\* on the printed ramp. Since both start from the same points, this confirms the tool, not the data sheet.
- Black-and-white stocks from data sheets can be made without new tooling; shipping one is its own issue, which bakes it and credits its sheet.
- Paper profiles aren't made by the tool. Proof's black-and-white stocks print on Negs' Multigrade RC Deluxe grade 2; another paper or grade needs the tool extended.
- The tool runs only on a developer's Mac with numpy, scipy and colour-science, like the bake, and isn't run in CI.
