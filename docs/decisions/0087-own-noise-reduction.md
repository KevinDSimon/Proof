# 0087. Proof's own noise reduction, the same at every render size

Date: 2026-12-07
Status: Accepted. Replaces the noise reduction part of [0016](0016-detail-sharpening-noise.md).

## Context
Issue #442: the canvas should show the noise reduction the export will have, at any zoom. `CIRAWFilter` smooths by an amount that depends on the decode scale: with luminance and color at 1, a half- or quarter-size render of an iPhone DNG changed two to three times as much as the full-size render shrunk to that size, and a Leica M11 DNG about half as much. The other choices the issue named, decoding at another scale or correcting the amount per scale, would each need a correction fitted to every camera and decoder.

## Decision
- From process version 10 Proof reduces noise itself (`NoiseReduction`) and gives `CIRAWFilter` 0 for luminance and color, and the camera's own `detailAmount`. This costs no render time on Apple's decoder or `8.dng`, unlike sharpening at 0 (decision 0075).
- It runs right after the decode, before lens corrections, so it works on pixels nothing has resampled. A JPEG or HEIC isn't smoothed, as before.
- It works on the square root of linear light, split into brightness and two color differences, with a separable blur that averages only pixels of similar brightness, so edges stay and color doesn't bleed across them.
- Brightness: σ 1.4 pixels of the photo at full size. Detail narrows how different two pixels may be and still be averaged. At 100, 85% of the smoothed brightness replaces the photo's.
- Color: σ 5 × √amount pixels of the photo at full size, replacing the photo's color differences fully from 50 up.
- The color σ scales with the decode. The brightness σ scales with the decode to the power 0.8, because a small render has less noise to find and a σ in proportion smoothed less than the export shrunk to that size.
- The sliders, their 0 to 100 range and the camera's defaults are unchanged. Edits saved before version 10 keep the decoder's noise reduction and render as they did.

## Consequences
- With both amounts at 100, the change a half- or quarter-size render shows is within a quarter of the change in the full-size render shrunk to that size, on both DNGs (`NoiseReductionTests`).
- Brightness noise reduction now works at every ISO. Apple's did almost nothing at ISO 64, so the same number smooths more on a low-ISO photo than it did. The strength was judged by eye on ISO 40 and 64 photos with the exposure raised; no real high-ISO photo was available.
- At the camera's default of color 50, the finest reference renders at 100% change by up to 26 steps of 255 at edges.
- A noise reduction change no longer repeats the RAW decode.
- The default color noise reduction is now a Proof stage on every RAW render.
- Under a DNG's own `9.dng` decoder, which has no color noise reduction, Color Noise Reduction starts at 0 and now has an effect when raised.
- Speed, at 3456×2234 on a 16 GB M2 with a 60 MP Leica DNG: with the embedded profile, whose defaults are 0, an exposure drag takes the same time as before. With Apple's profile, whose color default is 50, a frame took about 25 ms against 12.
- The timing run fails five checks, with the same numbers on `main` before this change. The cause is the two halves of decision 0075, each enough on its own: the `.dng` decoders are slow at `sharpnessAmount` 0, and Proof's sharpening stage adds time under a diffusion filter. With both removed from `main`, the diffusion check passes, with exposure drags of 76 to 86 ms against 105 to 140 and more with either one. This stays open in #442.
