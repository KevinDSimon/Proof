# Adding film stocks from data sheets

This is how to make a film stock for Proof from a manufacturer's data sheet, for stocks that spektrafilm, Negs and Fotufilm don't have. It follows spektrafilm's profile creation by Andrea Volpato, as Negs has written it up (`docs/adding-film-stocks.md` in [Negs](https://github.com/noahhaasis/negs), commit 91bf26d), and covers the steps Proof's bake needs. The reasons for the choices are in [decision 0071](decisions/0071-film-stocks-from-data-sheets.md).

`scripts/film-datasheet.py` does the work for black-and-white negative film. Color negative film needs a larger tool, #416; the steps it will take are listed at the end. Shipping a stock made this way is an issue of its own, which bakes it and adds it to the film picker.

## What a stock is made of

A stock is a profile in spektrafilm's JSON format. For a black-and-white negative it holds:

- the spectral sensitivity, as log10 values at 5 nm steps from 380 to 780 nm, `null` where the sheet doesn't measure it;
- the characteristic curve: density over base against log exposure, as a sum of normal CDFs (`density_curves_model`) and sampled from −3 to 4;
- the base density, the development time and the paper it prints on (`target_print`).

spektrafilm simulates the film from these. The bake then turns the simulation into the tables Proof ships (decision 0065, and decision 0070 for black-and-white stocks).

## Judging a data sheet

Before digitizing, check the sheet against this list and write the answers into the stock's `recipe.json`.

1. Document code, edition and year, its URL and the file's SHA-256. Prefer the oldest edition with the original plots. Don't commit the PDF.
2. Whether the plots are vector paths, which can be read exactly, or raster images, which have to be traced by hand.
3. Spectral sensitivity: the wavelength range, the density it's measured at (for example 1.0 above gross fog) and whether the axis is log or linear. Only its shape is used.
4. Characteristic curve: the exposure axis (log lux-seconds, or camera stops, which are 0.30103 log units each), the densitometry (diffuse visual for black-and-white, status M for color negative), the developer, dilution, time, temperature and agitation. One curve per development time; pick the one the stock is usually shot at.
5. RMS granularity and its aperture, for the grain.
6. For color negative: the minimum-density and mid-scale neutral spectral densities, and per-dye spectra if printed.
7. Which paper the stock prints on.

A sheet without spectral sensitivity or without a characteristic curve can't make a stock. A color negative sheet without both a minimum and a mid-scale density spectrum can't either.

## Steps for a black-and-white negative

### 1. Digitize the curves

Copy each curve out of the PDF as numbers. From a vector PDF, read the curve's path with PyMuPDF (`page.get_drawings()`) and map page coordinates to the axes from at least three labeled ticks per axis; every tick should land within 0.2% of the axis span. From a raster plot, use WebPlotDigitizer and keep its project file; take at least 30 points, more in the toe and shoulder.

Write two CSVs into `scripts/film-sources/<stock>/`, each with a header row:

- `density_curve.csv`: log10 exposure in lux-seconds, total density with the base included.
- `log_sensitivity.csv`: wavelength in nm, log10 sensitivity.

Only the first two columns are read. Keep each point's PDF or pixel coordinates in the columns after them, so the trace can be checked against the sheet.

### 2. Write the recipe

`scripts/film-sources/<stock>/recipe.json` holds what the CSVs can't:

| Key | Meaning |
|---|---|
| `stock`, `name` | The profile's file name and the stock's name. |
| `channel_model` | `bw`. |
| `development_time` | The minutes of the curve that was digitized. |
| `target_print` | The paper's profile name, `ilford_mgrc_deluxe_grade2` for the black-and-white stocks Proof ships. |
| `reference_illuminant` | The light the sensitivity is balanced for, usually `D55`. |
| `source` | The document, URL, SHA-256, which panel each CSV came from with its conditions, and who digitized it. |
| `base_density` | The density of the base and fog. Sheets rarely print it alone; take a value just below the curve's lowest point. |
| `max_density` | The density the shoulder rolls off towards past the last digitized point. |
| `midgray_density` | The density over base that an 18.4% gray should reach. Proof's black-and-white stocks use 0.75. |
| `sensitivity_last_nm` | Where to stop the sensitivity when the plot runs off its lower edge. |
| `layers` | How many normal CDFs fit the curve, usually 4. |
| `rms_granularity` | The sheet's diffuse RMS granularity, for the stock's grain. The bake adds it to the grain settings. |
| `density_tolerance` | How far, in density, the fit may be from any digitized point. 0.01 for a vector trace, about 0.03 for a raster trace. |
| `assumptions` | Each value above that the sheet doesn't print, in a sentence. |

### 3. Fit and scale

Run the tool with spektrafilm checked out by `scripts/bake-film-tables.sh` and a Python environment with numpy, scipy and colour-science:

```sh
python -I scripts/film-datasheet.py scripts/film-sources/<stock> build/film-sources/<stock>.json
```

It does what spektrafilm's creator and Negs' black-and-white preparation do:

1. Continues the digitized curve past its ends, keeping the slope at each end and approaching `base_density` below and `max_density` above. This is a guess where the sheet has no data, so it gets 0.3 of the digitized points' weight in the fit.
2. Fits the density over base as a sum of normal CDFs whose amplitudes add up to `max_density` minus `base_density`, and stops if any digitized point is further than `density_tolerance` from the fit.
3. Moves exposure zero to where the curve reaches `midgray_density` over base.
4. Resamples the sensitivity at 5 nm steps and scales it so the spectrum spektrafilm reconstructs for an 18.4% gray under `reference_illuminant` exposes the film by exactly 1. Without this the stock would be over- or underexposed by however far the sheet's sensitivity units are from spektrafilm's.

It writes the profile and prints a report: the largest distance from a digitized point, and the exposure range the sheet measured.

### 4. Check it

Compare the profile with another profile of the same stock, or of a similar one Proof ships, and print a gray ramp through the paper:

```sh
python -I scripts/film-datasheet.py scripts/film-sources/<stock> build/film-sources/<stock>.json \
  --compare <other profile>.json --paper <paper profile>.json
```

It passes when, over the exposures the sheet measured, the curves are within 0.02 density of each other, the midgray exposure is within 0.001 of 1, and the printed ramp from 5 stops under to 5 over differs by at most 1 in lightness (L\*). Against a different stock the curve check fails by design; read the printed ramp to see how the new stock differs.

Then bake the profile with the other black-and-white stocks and look at it on real photos next to them, at the same exposure.

## Calibration run

The tool was checked by re-deriving Kodak Tri-X 400 in D-76 for 8 minutes, which Proof ships from Negs' profile (#391), from the same digitized points Negs made from Kodak's data sheet F-4017. They are in `scripts/film-sources/kodak_trix400_d76_8min`.

```sh
python -I scripts/film-datasheet.py scripts/film-sources/kodak_trix400_d76_8min build/film-sources/kodak_trix400_d76_8min.json \
  --compare <negs>/data/profiles/kodak_trix400_d76_8min.json \
  --paper <negs>/data/profiles/ilford_mgrc_deluxe_grade2.json
```

| Check | Result |
|---|---|
| Largest distance from a digitized point (137 points) | 0.0041 D |
| Largest curve difference from the shipped profile, over the measured exposures | 0.0032 D |
| Largest log sensitivity difference | 0 |
| Midgray exposure | 1.000 for both |
| Printed gray ramp, 5 stops under to 5 over | at most 0.27 L\*, at 1 and 2 stops over |

Both profiles come from the same points by the same method, so this checks that the tool reproduces Negs' preparation, not that the data sheet is right. To see how much careful digitizing matters, the run was repeated with 30 points per curve, each moved at random by up to 0.01 in log exposure and in density, and by up to 1.5 nm and 0.02 in log sensitivity, as a hand trace of a raster plot might be: the curve stayed within 0.0096 D over the measured exposures, the log sensitivity within 0.11, and the printed ramp within 0.09 L\*.

## Versions, credits and licence

- A stock's tables are versioned by the spektrafilm version or commit they are baked with, as every stock's are (decision 0065). A stock made again from the same sheet, for example after a digitizing error is fixed, gets a revision after a hyphen, such as `28bf883-2`; the old tables stay, so saved edits keep rendering as they did.
- The profile's `metadata.version` is `proof-datasheet-1`. A change to the tool that changes the profiles it writes moves it to the next number.
- A profile made with the tool is licensed CC BY-SA 4.0, as spektrafilm's profiles and method are. Its `metadata` names the data sheet with its URL and SHA-256, credits spektrafilm and Negs for the method, and lists the recipe's assumptions. The manufacturer keeps the rights to its data sheet.
- When a stock ships, `Sources/ProofKit/Films/CHANGELOG.txt` says how it was made and from which sheet, and `App/Proof/Credits.rtf` and the README credit the sources. Points digitized by someone else, as the Tri-X points were by Negs, are credited to them in the recipe and in both places.

## Color negative film

Color negative film needs the rest of spektrafilm's creator, which isn't public in its current form; Negs estimates the tool at 1,500 to 2,000 lines of Python. Its steps, which #416 builds:

1. Digitize the blue, green and red sensitivities and characteristic curves (status M, base included), and the minimum-density and mid-scale neutral spectra.
2. Fill the dye spectra from a generic set (spektrafilm's `generic_a`) where the sheet doesn't print them, and fit their shift, stretch and scale, with masking-coupler bands, so the three dyes add up to the mid-scale neutral minus the minimum density.
3. Separate the three layers by inverting the densitometer's crosstalk, fit each curve as normal CDFs, and correct the curves until a gray ramp from 2 stops under to 6 over prints neutral on the target paper.
4. Scale each channel's sensitivity so an 18.4% gray exposes it by 1, and fit the stock's spectral upsampling window. Without the window, colors are off by up to ΔE 19.
5. Solve the neutral print filters for the target paper, set the grain from the sheet's RMS granularity, and check: neutral grays, the axis calibration, and a comparison with a similar stock Proof ships.
