# 0075. Proof's own sharpening, the same at every render size

Date: 2026-12-03
Status: Accepted. Replaces the sharpening part of [0016](0016-detail-sharpening-noise.md).

## Context
Issue #439: the canvas should show the sharpness the export will have, at any zoom, with a film and without, so a photo that is soft can be told from one that only looks soft on the canvas.

Decision 0016 left sharpening to `CIRAWFilter`. Measured again on the sample (Leica M11, ISO 64), the decoders don't agree with each other or with themselves across sizes:
- Apple's decoder (version 8), which the Apple profile uses, and the `6.dng` to `8.dng` decoders don't sharpen at a decode scale of 0.5 or below. A fit-to-window canvas of a large photo shows none of the export's sharpening. With Proof's sharpening off, the 100% render's fine contrast rises 62% from sharpening at half size and 27% at quarter size in the shrunk export, and 0% on the canvas.
- `9.dng`, which the embedded profile uses on the Mac, sharpens at every scale with a radius in the decode's pixels, so a small render is sharpened far more than the export shrunk to its size. Its default amount is 0.5, not 1, and its response isn't linear in the amount. The iOS simulator uses `8.dng` for the same profile, so the same edit sharpened differently on the two.

Negs, whose film Proof follows (decision 0065), sharpens in its scanner stage after the film and print: an unsharp mask in linear light, `out = in + 0.7 × (in − blurred)` with a Gaussian of σ 0.7 pixels, before output encoding (`ScannerParams.unsharp_mask = [0.7, 0.7]`; github.com/noahhaasis/negs, `crates/spektrafilm-core/src/stages/scanning.rs`, `crates/spektrafilm-model/src/diffusion.rs`, GPL-3.0). Its σ is in pixels of whatever it renders, which for its preview is capped at 12 MP. Proof's film halation at 100 already uses Negs' defaults exactly, scatter included, so the softer look of Proof's film renders came from the missing scanner sharpening, not from a wider halation.

## Decision
- From process version 8 Proof sharpens with its own unsharp mask (`Sharpening`) and sets `CIRAWFilter.sharpnessAmount` to 0, for every photo the decoder could sharpen. A JPEG or HEIC, which its camera sharpened, isn't sharpened, and the Detail card still leaves its slider out.
- It runs in linear light right after the film stage, where Negs' scanner sharpens, so the film's grain and halation are sharpened as in Negs. Without a film it runs at the same point. A pixel never goes below 0 unless it already was.
- Its radius is sized on the photo, never in render pixels, so the canvas at any zoom and the export match:
  - With a film, in micrometers of a 35 mm frame against the photo's long edge, as the film's grain and halation are: Negs' 0.7 pixels at 12 MP (4243 pixels across a 3:2 frame) is 5.8 µm, and the amount is Negs' 0.7.
  - Without a film, in pixels of the photo at full size: σ 1.2 times the decode scale, and the amount is the camera's default `sharpnessAmount`. Fitted against each decoder's default at 100% over σ and amount, this matched Apple's decoder best on the Leica (amount 1.03 at σ 1.2) and `8.dng` on an iPhone 12 MP DNG (1.01 at σ 1.2), with about a third of the decoder's change left unmatched, the share its own nonlinear processing adds. `9.dng`'s default of 0.5 fitted 0.62, so its photos become a little softer at 100% and much less harsh when small. A µm radius here would have put an iPhone's sharpening at 0.67 pixels against the decoder's 1.4: the decoder's sharpening follows the sensor's pixels, not the frame.
- Each tap of the blur weighs the Gaussian's share of that pixel, not its value at the pixel's center, so a blur well under a pixel, as in a small render, still spreads the light it should. Below σ 0.2 pixels the blur moves under 1% of a pixel's light and the stage is skipped.
- The slider mapping: the Detail card's Sharpening Amount still runs from 0 to 100, and 50 is one unit of the amount. Without a film one unit is 1, the same as `sharpnessAmount`'s scale before, so the slider starts at the camera's default (50 for a default of 1) and a saved value means what it meant. With a film one unit is 0.7, Negs' setting, so the slider starts at 50 whatever the camera's default, and 100 sharpens by 1.4. Reset returns to these starting points. A saved non-default value at version 8 keeps its number and sets the amount by this mapping.
- No control is added to the Film card. The film's sharpening is the scanner's and lives in the Detail card with the rest.
- Edits saved before version 8 keep the decoder's sharpening and render as they did, the slider still mapping to `sharpnessAmount`. Choosing a film for a photo without one brings its edit to the current version, as for decision 0065's decode, so the film gets this sharpening.
- Noise reduction stays the decoder's. It changes with decode scale too, but differently: on the iPhone DNG, luminance and color noise reduction at full strength change a half- or quarter-size render two to three times as much as they change the full-size render shrunk to that size, and on the Leica about half as much. That is its own issue, not part of this one.
- iPad and iPhone render through the same `ProofKit` stage, so an edit looks the same there. Their Sharpening slider follows the same mapping (decision 0051).

## Consequences
- The canvas, thumbnails and export show the same sharpening at every size, to within a third of the sharpening's effect in the tests. At fit-to-window a large photo's sharpening is mostly below what its pixels can show, as in the export shrunk to that size.
- A Sharpening change no longer repeats the RAW decode at version 8; it reruns only the stages after the film.
- The stage costs two passes of up to 2 × ⌈3σ + 0.5⌉ + 1 samples each, 13 at full size on the 60 MP sample with a film.
- Reference renders at 100% and the embedded profile's fit change. Mac and iOS now sharpen an embedded-profile edit alike.
- Masking, radius and detail controls, as in Lightroom, could be added later as more controls on the same stage; changing the stage's defaults again needs a `processVersion` bump.
