# 0094. Scanned negatives replace the paper print

Date: 2026-12-14
Status: Accepted (#575)

## Context
Every color, cine and black-and-white negative has printed on its profile's paper (decision 0065): Portra Endura, Crystal Archive, 2383 or Multigrade. For someone who shoots digitally and prints the exported file, the paper's contrast, dense blacks and color are a print before the real one. A lab scan keeps what the film itself adds, its color, grain, halation, softness and highlight roll-off, and leaves contrast to the tone sliders. Slides are already scanned with no paper (#394).

spektrafilm's `scan_film` setting, which the slide bake uses, reads a film's densities as the eye sees them under its viewing light. On a negative that gives the orange negative itself; spektrafilm doesn't invert it. Scanner makers don't publish how their software inverts, so the inversion here is Proof's own.

## Decision
- **New choices scan; saved edits print.** `film.scanned` is `true` for a scanned negative. Choosing a stock, switching Color and Black & White, and the Film previews set it where Proof has the stock's scan table, and leave it out otherwise. A film saved without it prints on its paper, as it did, so saved edits render unchanged and keep their process version; the paper tables stay in the app for them. There is no Scanned or Printed control (owner, #575), following decision 0077 for controls no longer offered. A scanned film without a scan table, as a newer Proof's edit could be, prints.
- **One table per stock.** The scan takes the print table's place after the expose and develop tables, which stay as they are, so a stock adds one 1.6 MB table, about 27 MB for the seventeen negatives. A scanned film always renders through the split tables, so no second single table is baked. Grain, halation and softness apply between the tables as before.
- **The inversion** (`scripts/film-scan.py`), computed from the stock's expose and develop tables and the dye and base spectra in its profile:
  1. The negative is read as a lab scanner reads it: its spectral transmittance through three narrow bands at the status M peaks (645, 535 and 445 nm), the densities a negative's data-sheet curves are measured in and scanners are built around. A black-and-white negative's silver is neutral, so each channel is its one density. The color filters (decision 0074) change only the exposure, so they apply as before.
  2. Each channel's density above mid gray, divided by that channel's contrast, gives back the scene's exposure. Each channel's contrast is measured from mid gray to 3 stops over it, so a gray lands neutral at both points. Measured at mid gray alone, highlights came out about 5 b* warm.
  3. The film base, the density at no exposure, is each channel's black. This removes the orange mask.
  4. One shoulder, the same in all three channels, rolls the highlights off: linear up to 0.3 (about 0.7 stops over mid gray), then exponentially toward white, reaching 254 of 255 about 4 stops over mid gray. The same curve in every channel keeps grays neutral.
  5. **The color is the stock's own print's, the tone the scan's.** In Oklab, each density keeps the scan's lightness and takes the hue that the stock's print table gives the same density. Its chroma is the print's for its lightness: the print's chroma divided by its lightness, times the scan's lightness. The print's lightness is held to at least 0.45 there (mid gray is about 0.57), so the paper's crushed shadows don't set it. A black-and-white stock has no color to take, so this step leaves it as it is.
- **Why the color comes from the print.** Read alone, the negative gives back about what the camera recorded. On the Portland Head Light photo (L1001014) through Portra 400, the sky came out lavender and the late light lost its warmth. The digital sky's hue, about 271° in CIELAB, passed through unchanged, and the ColorChecker's blue reached chroma 67 against the print's 41. Portra's character, its teal skies and warm light, is in how its print renders color: the print turns a blue sky about 15° toward cyan. Lab write-ups describe real Portra scans the same way. The print table reads the same developed density as the scan, so taking its color needs no data beyond what each stock already ships, and it works the same for every stock. Through Portra 400 the blue patch is now at hue 279° and chroma 43, against the print's 282° and 41. A gray carries the print's slight cast: through Portra 400 it is within 6 of 255 of neutral, as on the print.
- **A scan of the stock, not of a scanner.** It has no Frontier or Noritsu tone curve or color. A scanner preset is a possible follow-up.

## Validation
The issue asked for lab scans of a ColorChecker shot on each stock. None could be found published for Portra 400 or Tri-X 400. The evidence used, all for checking only, with nothing committed:
- **Proof's renders.** A digital ColorChecker 24 and a gray ramp, rendered through each stock's tables, printed and scanned (`scripts/film-scan-compare.py`).

  | Portra 400 | Paper print | Scan |
  |---|---|---|
  | Mid gray (sRGB) | 116, 118, 118 | 119, 119, 119 |
  | Gray patches, largest a* or b* | 1.8 | 1.8 |
  | Black patch, L* | 9.8 | 18.3 |
  | White patch, L* | 82.9 | 87.4 |
  | ΔE00 from the digital chart, mean and max | 6.5, 13.2 | 5.9, 12.6 |

  The negative inverted alone, before step 5, was 4.5 and 10.9 from the digital chart. Step 5 moves the scan toward Portra's own color and away from the camera's on purpose.
- **A real photo.** L1001014 (Portland Head Light, Leica M), rendered printed and scanned through both stocks at the Exposure Auto gives a new choice (`FilmScanTests`, with `PROOF_SCAN_PHOTO`). Scanned, the rocks and the grass on the hill hold detail the print leaves nearly black, the sky keeps Portra's blue and the late light its warmth. Through Tri-X 400 the scan opens the rocks that Multigrade prints almost black.

  Tri-X 400's scan is neutral at every step, with mid gray at 119. Its shadows hold more than on Multigrade: 2 stops under mid gray scans at 57 against 38 on the paper.
- **A fixed-setting lab scan series.** Dehancer's Portra 400 exposure test (https://www.dehancer.com/learn/articles/Kodak-Portra-400-Exposure-test): one scene from −3 to +7 EV, Hasselblad 503cw, Noritsu HS-1800, with white balance set on the normal frame and copied to the rest. No frame clips, even at +7. From the normal frame to +7 the median brightness rises only about 1.8 stops, too little for any fixed curve, so the Noritsu was still setting each frame's density. The series supports a shoulder instead of a clip but can't set the shoulder's length. Its highlights turn yellow-green and its shadows cyan from +5 EV, as the article says.
- **How the two scanners differ, by lab accounts.** None of these give measurements. The Frontier holds highlights more aggressively, with more contrast and heavier tone mapping. The Noritsu is flatter, closer to a raw file, and a little more neutral (Find Lab, https://thefindlab.com/2016/02/01/frontier-and-noritsu-contrast-comparison/; Optik Oldschool, https://www.optik-oldschool.com/blogs/blog/why-we-prefer-frontier-scans-for-opticolour200; Carmencita, https://carmencitafilmlab.com/?p=35292; Lazarus, https://www.lazaruslab.com.au/frontier-vs-noritsu). Since both scanners set density per frame, Proof's scan is neutral and fixed, as a Noritsu scan with its settings held. The shoulder holds highlights less far than a Frontier's.
- **Open-source inversions.** RawTherapee's Film Negative tool (rtengine/filmnegativeproc.cc) raises each channel to its own power, anchored so a reference gray comes out neutral, and clips at white. That is the same per-channel method as step 2. darktable's negadoctor adds a shared highlight compression, paper gloss, as step 4 does.

### Every other negative
The second half of #575 baked the same inversion, with no per-stock setting, for the other fifteen negatives: Portra 160 and 800, Ektar 100, Gold 200, Ultramax 400, C200, X-TRA 400 (at `0.3.4-2`), Pro 400H, Vision3 50D, 250D and 500T, CineStill 800T, HP5 Plus, Delta 3200 and Acros 100 II. CineStill's Negs profile carries the same `wavelengths`, `channel_density` and `base_density` as the converted profile `scripts/film-negs-profile.py` writes, so the scan reads either; the bake reads the converted one.

| Stock | Mid gray (scan) | Gray patches, largest a* or b*, print and scan | Black patch L*, print and scan | ΔE00 mean, print and scan |
|---|---|---|---|---|
| Portra 160 | 117, 120, 119 | 2.3, 2.3 | 10.6, 19.0 | 6.9, 6.2 |
| Portra 800 | 118, 119, 119 | 1.3, 1.3 | 10.6, 18.8 | 5.8, 5.0 |
| Ektar 100 | 118, 119, 119 | 2.4, 2.3 | 9.2, 15.5 | 7.4, 6.8 |
| Gold 200 | 118, 119, 119 | 1.9, 1.9 | 9.8, 17.9 | 6.0, 5.2 |
| Ultramax 400 | 118, 119, 119 | 1.6, 1.5 | 10.6, 19.0 | 5.5, 4.7 |
| C200 | 118, 119, 120 | 3.9, 4.0 | 6.4, 18.1 | 6.1, 5.7 |
| X-TRA 400 | 118, 119, 120 | 3.2, 3.0 | 5.6, 16.9 | 6.7, 6.3 |
| Pro 400H | 117, 119, 119 | 4.5, 4.3 | 7.2, 17.9 | 6.1, 5.2 |
| Vision3 50D | 117, 120, 119 | 6.4, 6.8 | 5.8, 19.7 | 6.8, 5.5 |
| Vision3 250D | 117, 119, 120 | 6.5, 7.0 | 5.7, 18.8 | 7.4, 5.7 |
| Vision3 500T | 118, 119, 120 | 6.9, 7.3 | 5.8, 19.1 | 8.1, 6.6 |
| CineStill 800T | 117, 119, 121 | 4.4, 4.5 | 11.7, 18.2 | 7.5, 6.6 |
| HP5 Plus | 119, 119, 119 | 0, 0 | 9.8, 15.5 | 21.2, 20.5 |
| Delta 3200 | 119, 119, 119 | 0, 0 | 11.6, 6.7 | 21.4, 21.5 |
| Acros 100 II | 119, 119, 119 | 0, 0 | 11.8, 20.9 | 18.1, 17.8 |
| FP4 Plus (#574) | 119, 119, 119 | 0, 0 | 9.1, 17.6 | 20.9, 19.5 |
| T-MAX 100 (#596) | 119, 119, 119 | 0, 0 | 11.4, 14.9 | 19.2, 18.9 |
| T-MAX 400 (#596) | 119, 119, 119 | 0, 0 | 11.4, 21.1 | 19.1, 18.5 |
| T-MAX P3200 (#596) | 119, 119, 119 | 0, 0 | 9.4, 16.4 | 19.0, 18.3 |

Mid gray is from `scripts/film-scan.py`; the rest is from `scripts/film-scan-compare.py`. A black-and-white stock's ΔE00 is large because the chart is in color. In every color stock each gray patch keeps the print's cast, within 0.5 in a* and b*, except the black patch, which scans up to 1.2 closer to neutral; and the scan is a little closer to the digital chart than the print. L1001014 through each stock, printed beside scanned, shows the same as Portra 400: the rocks open up, whites reach full white, and the stock keeps its print's palette.

Where the stocks differ, it is their print's doing, not the scan's:
- **Vision3 50D, 250D and 500T** keep 2383's warm highlights and cyan-green shadows: a gray 3 stops over mid gray scans at about 244, 240, 227, as cream as the print's 216, 213, 203. The tungsten 500T scans with the print's daylight balance, so a daylight photo doesn't turn blue.
- **CineStill 800T** keeps its print's slight green in the highlights, a* about −4.5 on the white patch, as on Portra Endura.
- **C200, X-TRA 400 and Pro 400H** keep Crystal Archive's green-cyan shadows, a* about −3 on the black patch.
- **Delta 3200**'s toe is flat from 5 to 4 stops under mid gray, on paper as in the scan, so its deepest shadows scan nearly black (4 of 255) where the other black-and-white stocks hold some detail. Its black patch is darker scanned than printed only because Multigrade's black is 28 of 255.
- **FP4 Plus** (#574), the first stock added after the scan, scans from its expose and develop tables as the others do. Its toe is steeper than HP5 Plus's and Tri-X 400's: 4 stops under mid gray scans at 12 of 255 against 13 and 18, and 5 under at 1 against 4 and 7, while 1 and 2 stops over scan at 166 and 214 against HP5 Plus's 165 and 210. No published lab scan of a gray scale or ColorChecker on FP4 Plus could be found. Reviews of real FP4 Plus scans describe the same: deep blacks, strong contrast and highlights that keep detail (Shoot It With Film, https://shootitwithfilm.com/ilford-fp4-film-review/, HC-110 B), shadows that block up at box speed and open at EI 64 (Tobias Key on Emulsive, https://emulsive.org/reviews/film-review-finding-my-do-anything-film-for-4x5-a-tale-of-ilford-fp4-plus-and-hp5-plus-by-tobias-key), and much more room for overexposure than for underexposure, as Ilford's fact sheet says (Emulsive, https://emulsive.org/reviews/ilford-fp4-plus-35mm-120-format-and-sheet-film). None of these name the scanner, so they are a check on character, not on values.
- **T-MAX 100, 400 and P3200** (#596) scan the same way. T-MAX 100, from Negs' Fotufilm profile, has the steepest toe of the black-and-white stocks: 4 and 5 stops under mid gray scan at 9 and 2 of 255, against FP4 Plus's 12 and 1. T-MAX 400 and P3200, made from Kodak's data sheets, have longer toes than Tri-X 400: 3 stops under scans at 42 and 30, against Tri-X 400's 35, and 1 and 2 stops over scan at 164 and 210, and 166 and 213, against Tri-X 400's 164 and 209. Reviews of real scans agree that T-MAX 100 is contrasty with deep blacks (Canon Classics, https://www.canonclassics.com/t-max-100/40-92/) and that P3200 at EI 3200 has dramatic contrast with shadows that go crunchy (PetaPixel, https://petapixel.com/2026/11/13/speed-drama-and-unapologetic-grain-the-case-for-kodak-t-max-p3200/). For T-MAX 400 they disagree with the sheet's toe: at box speed, one reviewer found that HP5 Plus held more shadow detail and that T-MAX 400 took its deepest shadows straight to black (Ted Ayre on 35mmc, https://www.35mmc.com/12/03/2023/kodak-t-max-400-is-it-my-cup-of-t-grain-quick-film-review-by-ted-ayre/). Proof keeps the profile as Kodak's curve gives it. None of the reviews name the scanner, so they check the film's character, not exact values.

On the GPU, the scan table's 65-point lookup moves mid gray by up to 3 of 255 more on X-TRA 400, Ultramax 400, Vision3 50D and CineStill 800T, where a channel's curve is steep between the table's points. `FilmScanTests` checks every scanned stock: mid gray within 3 of neutral (5 on those four), and each gray step within the print's own cast at that step plus 4, or 8 where the print is nearly neutral.

What remains: a ColorChecker shot on Portra 400 and Tri-X 400 next to a raw capture of the same chart, scanned at a lab, would check the color patches. Until then, color is checked against the digital chart and spektrafilm's spectral model only.

## Consequences
- A scanned negative looks lighter and holds more shadow detail than the print. Its whites reach full white where the paper stopped near 0.93, and contrast is left to the tone sliders. Its colors are the print's, so switching from print to scan changes the tone, not the stock's palette.
- Every color, cine and black-and-white negative scans on a new choice. A stock added later needs nothing beyond adding it to the scanned list in `scripts/bake-film-tables.sh`: the inversion and the color come from the tables and profile each stock already has.
- `scripts/bake-film-tables.sh` bakes a stock's scan table after its split tables, for the stocks it lists as scanned.
- The scan tables are computed by Proof from spektrafilm's tables and profiles. `CHANGELOG.txt` beside them says so, as their licence asks.
