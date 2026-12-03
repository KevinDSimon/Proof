# 0070. Black-and-white stocks

Date: 2026-12-02
Status: Accepted

## Context
Issue #391 adds the first black-and-white stocks: Kodak Tri-X 400, Ilford HP5 Plus, Ilford Delta 3200 and Fujifilm Acros 100 II. The owner asked for Tri-X 400, HP5 Plus and Delta 3200, each with its own grain.

spektrafilm has no black-and-white stock in a release, and none of these four on any branch. Negs ships all four in spektrafilm's profile format under CC BY-SA 4.0: HP5 Plus, Delta 3200 and Acros 100 II adapted from Fotufilm, and Tri-X 400 in D-76 for 8 minutes, prepared for Negs from Kodak's data sheet F-4017 and marked experimental there. Each names Ilford Multigrade RC Deluxe grade 2 as its paper, which Negs prepared from Ilford's data sheet. A color paper can't print black-and-white film.

spektrafilm 0.3.4, which bakes every other stock (decision 0065), has no pipeline for a one-channel emulsion. Commit 28bf883 on spektrafilm's experimental branch, which every stock's grain already comes from (decision 0066), has one, but its 3-table bake expects three channels and fails on one.

## Decision
- The four stocks are baked from Negs' profiles at commit 91bf26d with spektrafilm at commit 28bf883, and saved edits record `28bf883` as their version (`Film.blackAndWhiteVersion`). The single table comes from `spektrafilm-lut build` at that commit. `scripts/film-bake-bw.py` runs the same simulation at the same points for the split tables and writes the film's one channel in all three, so the film stage reads them as it reads a color stock's. No change to the film stage's tables or kernels was needed.
- Each prints on Ilford Multigrade RC Deluxe grade 2, as its profile names. Paper grades are out of scope.
- Each profile names its development as `default_development_time`, which spektrafilm at 28bf883 doesn't read; left alone it would take the middle of the profile's times. `scripts/film-negs-profile.py` keeps only the named time: HP5 Plus 6.5 minutes in Ilfotec HC 1+31, Delta 3200 9 minutes in DD-X 1+4, Acros 100 II 7 minutes in D-76, and Tri-X 400 8 minutes in D-76.
- Delta 3200 is the stock shot at EI 3200, as the issue asks. Ilford's fact sheet draws the DD-X 1+4 curve at 7, 9, 12 and 16 minutes, and gives 9½ minutes for EI 3200 (8 for EI 1600, 12½ for EI 6400). The profile's 9-minute curve is the drawn curve nearest that time, and Negs uses it as the default; it is about a third of a stop less developed than Ilford's EI 3200 time. Proof keeps it rather than interpolating a curve Ilford doesn't print.
- Grain is one silver layer, so it has no color: `FilmGrain` draws it once from the film's one channel through the profile's sublayers and adds it to every channel alike. Its size comes from each stock's RMS granularity in Negs' `data/presets/grain.toml` (Tri-X 400's is 17, Kodak's figure), with spektrafilm's black-and-white defaults for the rest. The profiles have four sublayers where spektrafilm's grain settings give three sizes; as in Negs' engine, the fourth takes the finest. Halation uses each profile's antihalation backing, as for the color stocks.
- The stocks are in the film picker's Black & White group, after the color and cine stocks.
- `processVersion` stays the same. The stocks are new, so no saved edit renders differently, and every existing reference render is unchanged.

## Consequences
- Tri-X 400 is experimental in Negs. It ships, as the owner wants it, and should be compared with the other three on real photos in the end-of-batch visual pass.
- Black-and-white stocks are the only ones baked at a spektrafilm commit rather than a release. When a spektrafilm release can simulate them, they can be baked again at that version, and edits saved with `28bf883` keep their tables.
- Building stocks from data sheets in Proof is #401. Color filters for these stocks are #398. Push and pull development, other papers and grades, and toning are not covered.
- The test that a black-and-white stock prints gray allows the three channels to differ by under one 8-bit level, since the single table stores each channel's half-float value separately. The test of the log exposure span allows a black-and-white stock's to start at −2.5, and keeps −3 for the color stocks: the black-and-white profiles record about six decades, from about −2.9, where the color stocks reach −4 or lower.
