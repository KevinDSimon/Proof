# 0068. Auto exposure with a choice of metering

Date: 2026-12-02
Status: Accepted

## Context
Negs (github.com/noahhaasis/negs, GPL-3.0, from spektrafilm) meters each photo before its film, with auto exposure on and center-weighted by default (`crates/spektrafilm-core/src/pipeline.rs`, `measure_raw_autoexposure_ev` in `stages/filming.rs`). The photo's middle tones then reach the film at middle gray, where its color layers stay in balance. Proof sent the photo to the film stage (decision 0065) at the exposure it had, so a dark RAW landed on the film's toe and took on a color cast. Issue #397 ports the metering, offers a choice of patterns, and settles how Auto relates to the person's own Exposure and to Match Camera Brightness (#389).

## Decision
- `Metering` in `ProofKit` ports Negs' patterns. The photo is rendered at about 256 pixels on the long edge, at Exposure 0, with the profile, white balance, detail, lens corrections and perspective of the edit and nothing after them, as the light reaches the film. Each pixel counts as the mean of its three channels, as Negs meters the film's exposure, and Exposure is set so the metered value lands at 0.18, middle gray in linear light. The value is rounded to a hundredth of a stop and kept within the slider's −5 to +5.
- The whole photo is metered, not the crop, as Negs meters before its crop. A crop made later doesn't leave Auto's value out of date.
- Four patterns of Negs' seven are offered: Center-weighted (a Gaussian about the center, σ a fifth of the long edge; the default), Matrix (a 5 × 5 grid, each zone weighed by a raised cosine of its distance from the center), Partial (a circle at the center, its radius 15% of the long edge) and Highlight-weighted (each pixel weighed by its brightness squared). On the test photos, in stops:

  | Photo | Center-weighted | Matrix | Partial | Highlight | Average | Median | Multi-zone |
  | --- | --- | --- | --- | --- | --- | --- | --- |
  | Leica M11 DNG (L1000725) | +0.14 | +0.22 | +0.80 | −1.15 | +0.13 | +1.96 | +0.76 |
  | iPhone DNG (IMG_5618), and its JPEG and HEIC | −0.69 | −0.71 | −0.09 | −1.79 | −0.91 | −0.66 | −0.30 |
  | `Tests/ProofKitTests/Samples/sample.jpg` | −0.03 | +0.05 | +0.61 | −1.30 | −0.04 | +1.73 | +0.58 |

  Average lands within a quarter stop of Center-weighted and Matrix, and Multi-zone within a quarter stop of Partial, so they add a name without a different result. Median ignores how bright the bright half is and can brighten a photo with a large dark area by two stops. Matrix lands close to Center-weighted on these photos but differs when the subject is off center, which is what it is for.
- The value is Exposure itself, on the visible slider, never a hidden gain. `basic.metering` saves the pattern beside it while Auto is on, and labels `exposure` as `whiteBalance` labels the temperature and tint: only `exposure` renders. Edits saved before it have no `metering`, which reads as off, and render as they did, so `processVersion` stays at 5.
- Choosing a stock turns Auto on, Center-weighted, when the photo's Exposure is still 0 with Auto off. A photo whose Exposure the person set, by hand, by Auto Tone or by a paste, keeps it. Amended 2026-12-03 (#437): this used to apply only to a photo with no film, so a photo that already had a film at Exposure 0 stayed unmetered when another stock was chosen, about a stop darker than Negs on the Half Dome sample through Portra 400. Negs meters before every film, and with Auto on Proof lands within about 0.1 stop of it there. Turning Auto off still puts Exposure back to 0, so the next stock chosen meters again; the owner accepted that. The stocks' previews show the metered Exposure in that case, so the photo looks as its tile did once the stock is chosen; None's preview shows the photo's own.
- Any change to Exposure the person makes turns Auto off and keeps the value moved to: the slider, its value field, Reset, the Film card's Reset, Auto Tone and a paste. This follows the white balance menu, which shows Custom once a slider moves, and the HIG's guidance to keep the person in control: an automatic setting gives way to a manual change instead of fighting it. Turning the switch off puts Exposure back to 0, the photo as the camera exposed it, so the switch shows what Auto did. Undo returns to the value before either.
- Auto meters when it is turned on, when another pattern is chosen, and when a stock is chosen at Exposure 0 with Auto off. It doesn't follow later changes to white balance or the lens corrections; choosing the pattern again or turning Auto off and on meters again. A metering that lands after the person has moved Exposure is dropped.
- Choosing a stock and the Exposure metered for it are one Undo step, however long metering takes: `StepCommitter` holds the step open until metering finishes, and the film still shows at once (#397). A result that no longer fits is dropped: when Undo, another stock, another photo or the person's own Exposure changed the edit while it metered, Exposure and Auto stay as they are, and Redo still brings the film back.
- On the Mac and iPad the Film card has an Auto Exposure switch below Exposure, with a spinner while it meters, and while it is on a Metering pop-up of the four patterns. The menu is hidden while Auto is off, where it would choose nothing. Basic in Fine-tune keeps its Exposure slider, the same value, without the switch.
- On iPhone, choosing a stock on the Film sheet meters as on the Mac, and Exposure turns Auto off. The sheet shows no switch or menu: its compact height of 300 points holds the films, Exposure and Temperature, and Center-weighted suits the quick edits the iPhone is for (decision 0051).
- Copy Settings' Exposure item copies the value with Auto off, since the value was metered on the copied photo. Metering each pasted photo on its own is left for later (#406).
- Match Camera Brightness (#389) joins the Metering menu as a fifth pattern, Camera, rather than a button of its own: both set Exposure automatically, they can't both be on, and one switch with a choice of how keeps the card short. `metering` would save `camera`; this version reads a pattern it doesn't know as off and keeps its Exposure.

## Consequences
- Choosing a film for a dark or bright photo no longer starts it on the film's toe or shoulder, and the person sees and can change the Exposure that placed it.
- The first choice of a stock costs one more 256-pixel render on the canvas's renderer, and one more on the previews' renderer with a second decode for the previews at the metered Exposure.
- Auto's value can be stale after the white balance changes a lot; the switch still shows on.
- Porting Negs' metering brings more of spektrafilm's methods into Proof's code, which is GPL-3.0 already (decision 0065).
