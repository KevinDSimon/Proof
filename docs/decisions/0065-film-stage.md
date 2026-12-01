# 0065. Film stage from baked spektrafilm tables

Date: 2026-12-01
Status: Accepted

## Context
Proof is moving toward film-first editing, where the person picks a film stock and exposure changes the result as it does on film: highlights roll off into the film's shoulder and shadows sink into its toe. spektrafilm by Andrea Volpato simulates color film spectrally, from the light that exposes each layer through development and printing on paper. The spike in #385 baked one stock into a 3D table with spektrafilm's own tool and found the table matches spektrafilm's per-pixel simulation to a mean ΔE2000 of 0.1 to 0.2 from −3 to +3 EV, with no pixel above 0.9. Issue #386 adds that table as a stage of the render pipeline.

## Decision
- The film stage runs after exposure, white balance, the lens corrections, perspective, spot removal, halation and bloom, and before tone. Halation already stands for light spreading inside the film, so the film sees it as part of the exposure. Exposure set before the stage moves the photo along the film's curve.
- The stage converts the linear working image (extended linear sRGB) to ACES AP1 primaries, adapting its white with CAT02 as the spike did, encodes it as ACEScct, looks it up in the stock's table with `CIColorCube`, and decodes the table's sRGB output back to linear. ACEScct holds about 15 stops above middle gray within the table's 0 to 1 input, so the shoulder is inside the table. The LUT stage (step 5) isn't used: it works in display sRGB and takes the edge value for anything above white, which cuts off the shoulder.
- The table's output is the print, so after the stage the photo is within the paper's range: Portra Endura's white prints at about 0.93, not 1. Highlights, Whites and the tone curve work on that print.
- The first stocks are Kodak Portra 160, Portra 400, Ektar 100, Gold 200 and Fujifilm X-TRA 400 (Superia X-TRA 400; spektrafilm has no Superia 400 under that name), each printed on Kodak Portra Endura. Choosing a paper is left for later.
- spektrafilm runs only when the tables are made. `scripts/bake-film-tables.sh` fetches spektrafilm at a pinned commit (3bb2c2d, version 0.3.4) into `build/film-bake`, which git ignores, and bakes each stock with `spektrafilm-lut build --input acescct --output srgb --topology 1lut --resolution 65`. The app contains only the tables, so no spektrafilm code ships in Proof.
- `scripts/film-table.py` stores each table as half floats after a short header, 1.6 MB instead of the `.cube`'s 10.7 MB. Rounding changes each value by at most 0.00025, under a tenth of an 8-bit step. The `.cube` reader isn't reused for this reason.
- Tables are named with the spektrafilm version they were baked with, as `kodak_portra_400@0.3.4.filmtable`. Tables reach people only in app releases, and a newer spektrafilm can shift a stock's colors, which would change saved edits. So the recipe saves `film` as the stock and its version, `null` for none. A saved edit keeps rendering with the version it recorded; a new choice takes the newest (`Film.currentVersion`). When spektrafilm is updated, the new version's tables are added and the old ones stay in the app, at 1.6 MB each. A way to move an edit to a newer version is possible later and isn't part of this. A stock or version without a table, such as one a newer Proof adds, is kept and renders as no film.
- `processVersion` is 3; edits saved at 2 have no film and render as they did.
- Film is a card with a switch, first among the edit cards, with a pop-up of None and the stocks. Choosing a stock turns the switch on. It is in Copy Settings, ticked by default, since a film suits other photos. iPad shows the card because it shares the Mac inspector; the iPhone control comes with the film-first editing screen (#388).

## Licences
- spektrafilm's code is GPL-3.0. Proof doesn't include it. Its README counts as derivative work any software that incorporates its code "or is directly inspired by its methods", which must then be GPL-3.0 too.
- The tables alone come under `SPEKTRAFILM_LICENSE.txt`, not the GPL, so shipping them in Proof doesn't make Proof GPL, and Proof could be sold with them built in. Porting spektrafilm's grain and halation in #387 does bring its methods into Proof's code, which makes Proof GPL-3.0. The owner has accepted that.
- Its profiles and the tables baked from them are CC BY-SA 4.0 (`SPEKTRAFILM_LICENSE.txt`, shipped beside the tables in `Sources/ProofKit/Films`). Every copy must name Andrea Volpato and link the project, carry the licence, and say if the files were changed and by whom. The licence asks for changes to be described in a `CHANGELOG.txt` beside it; the bake script writes one, describing the conversion to half floats. The Mac app's About window credits spektrafilm in `Credits.rtf` with "Film modeling powered by spektrafilm", the acknowledgement spektrafilm's README and CITATION.cff ask integrations for, followed by the tables' attribution. The README has the same credit.
- The licence also asks, beyond its legal terms, that the tables aren't sold as a LUT pack and that "spektrafilm" isn't used in product branding without asking. Proof uses the name only to credit the source.

## Consequences
- A film renders the same on every device, since the stage and its tables are in ProofKit.
- Grain, halation and the effects that spread across neighbouring pixels aren't in a table. At preview size they add about ΔE 1 on average in the spike; they come from the stock in #387.
- The stage adds a color kernel, a cube lookup and a second kernel per render. The tables take about 4.4 MB of memory each once read, and only stocks in use are read.
- Each stock adds 1.6 MB to the app for each spektrafilm version it is baked at.
