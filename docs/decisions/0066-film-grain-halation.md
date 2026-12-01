# 0066. Film grain and halation from the stock, ported from spektrafilm

Date: 2026-12-01
Status: Accepted

## Context
The film stage (decision 0065) prints a stock through one baked table, which can't hold grain, halation or anything else that spreads across neighbouring pixels. spektrafilm forms both inside its film simulation: halation in the light exposing the film, before it develops, and grain in the developed negative's dye clouds, which the print then reshapes. Proof's own Grain and Halation (decision 0028) were tuned by eye and act on the finished image. Issue #387 asks for each stock's own grain and halation, with Proof's controls as amounts of the film's.

## Decision
- A film with its own grain or halation goes through three tables instead of one, baked by `scripts/film-bake.py` with spektrafilm-lut's 3-table topology and split at the film's log exposure (`log_e_film`) and density (`cmy_film`). Halation goes between the first two tables and grain between the last two, where spektrafilm forms them. The exposure table has 33 points and the develop and print tables 65.
- spektrafilm-lut's log exposure wire spans every probe sample, including zero exposure at its 1e-10 floor, which stretched it over 13 decades of which the film uses 6. The bake script leaves zero exposures out of the span, which gives the develop table three times the points where the film records. Through the three tables a film then prints as through the single table to within 1 of 255 for 99% of colors, at most 2.4.
- With both amounts at 0, and for films saved before this, the single table is used, as it is the more exact of the two.
- Halation is spektrafilm's `apply_halation_um`, with each stock's parameters as its params builder sets them: scatter in the emulsion, a Gaussian core and an exponential tail that keep the light's total, then halation, three bounces off the film base, each √k wider and half as strong, renormalized. Stocks with a weak antihalation layer (Gold 200, X-TRA 400) get five times the red halation of the others. Two simplifications for speed: the scatter uses the mean of the three channels' widths with each channel's own core-to-tail weight, and the bounces are blurred on a copy whose pixels are a quarter of the first bounce's width, from the light before scatter.
- Grain is spektrafilm's `apply_grain_to_density_layers`: each channel's density is split into its three emulsion layers by a table baked from the stock's layer curves, and each layer's developed grains are drawn as a Poisson number (spektrafilm's Poisson seeds thinned by a binomial, which is one Poisson draw). Each layer's grain is blurred by its dye clouds and spektrafilm's final 0.65 pixels with a small Gaussian sampled as spektrafilm's is; Core Image's blur at that size took a fifth of the grain away. Proof blurs only the grain, not the whole density as spektrafilm does, so the photo isn't softened. spektrafilm's micro-structure only shows on pixels smaller than a micrometer and is left out.
- Both are sized in micrometers of spektrafilm's 35 mm frame against the photo's long edge at the render's scale. A smaller render has larger pixels holding more grains, so its grain averages out as the export's does when shrunk; no separate preview grain is needed. Grain is hashed from the pixel's position, so tiles of one render agree.
- spektrafilm 0.3.4 gives every stock the same grain parameters; stocks differ through their density curves and layers. Proof keeps that rather than tuning stocks by eye.
- The recipe saves `film.grain` and `film.halation`, 0 to 200 percent of the stock's own, 100 for a new choice. Halation includes the emulsion scatter: up to 100% it blends the scatter in, so at 0 the light stays where it fell. `processVersion` is 4. A film saved at 3 has neither, renders as it did with the Effects card's grain and halation, and saves without them; at 4 a missing amount reads as 100.
- While a film forms its own grain or halation, the render ignores the Effects card's, and the Effects card hides those sections. The Film card shows Grain and Halation sliders under the stock. The iPhone Effects sheet shows the film's amounts in place of Grain and Halation, since the stock is chosen on the Mac or iPad. Copy Settings carries them with the film.

## Measured
- Halation around a small light at 10 µm pixels matches spektrafilm's within 3% in the halo and within 12% (a sixth of a stop) in the light's first few pixels, where the mean scatter width shows.
- Grain RMS on even patches from fog to the shoulder, at 3.5 and 10 µm pixels, matches spektrafilm's within 5% on average and 12% at most, the random draws' own spread on those patches. `scripts/film-effects-fixtures.py` writes spektrafilm's results for Portra 400 and Gold 200 to `Tests/ProofKitTests/Samples/film-effects.json`.
- spektrafilm has no CineStill 800T, so Gold 200 is the reference render with heavy halation.

## Consequences
- Picking a stock gives its full look. At 100% view the film is softer than the digital file, as spektrafilm's scatter makes it: half the light spreads over about 4 pixels of a 60-megapixel frame.
- Each stock adds 3.5 MB to the app for its split tables, so the five stocks take 25 MB with the single tables.
- A film with its own grain and halation adds two cube lookups, seven blurs (four of them small), three grain passes and a grain blur of up to 147 samples per pixel to the render.
- With spektrafilm's methods in its code, Proof is GPL-3.0 (decision 0065).
