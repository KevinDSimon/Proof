# 0072. Match Camera Brightness

Date: 2026-12-02
Status: Accepted

## Context
A film's tone curve makes a photo brighter or darker than the camera showed it, even after Auto exposure has placed its middle tones at middle gray (decision 0068). Negs (github.com/noahhaasis/negs, `docs/exposure-placement.md`, GPL-3.0) has Match Camera Brightness for this: it sets Exposure so the photo through its film is about as bright as the preview the camera stored in the file. Decision 0068 settled that Proof offers it as a fifth Metering pattern, Camera, rather than a button of its own. Issue #389 ports the method and settles how it refuses, what it renders, and when it runs.

## Decision
- `CameraMatch` in `ProofKit` ports Negs' method. The preview is the largest the file stores, read with its orientation; a JPEG or HEIC, which is the camera's own rendering, serves itself when it stores none. Both the preview and the photo are compared at about 256 pixels on the long edge, over the central 80% of each edge, by brightness as a display shows it: Rec. 709's weights on the sRGB-encoded values.
- The photo is rendered as the person sees it, through its film, look and other adjustments, but uncropped, without layers, and without vignette, grain, halation or bloom, since the preview shows the whole frame and the effects aren't brightness. The crop's turns are left out too, since the preview is oriented as the camera held it.
- Exposure is set so that the mean difference at nine points of the brightness distribution, from 30% to 70%, is zero: the middle tones, where the camera's curve and the film's agree best on what brightness means. It is searched within ±3 stops, as in Negs, and rounded to a hundredth of a stop. Repeating it replaces Exposure; it doesn't add to it.
- A match that raises Exposure stops where it would add more than one percentage point of the photo at near white (0.97 encoded) to what the camera's exposure gives, so a dark scene isn't brightened until its highlights burn out.
- It refuses, leaving Exposure and Auto as they were, when the file has no preview, when the preview's shape (long edge over short) differs from the photo's by more than 3%, which means a different frame, when less than a fifth of the preview is in the middle tones (0.1 to 0.9 encoded), and when a match needs more than 3 stops. The Film card says why in a line below the Metering menu (below Exposure in Basic since #458), until Exposure changes or another photo is chosen.
- The photo is decoded once at its search's starting Exposure, and each Exposure tried is a gain in linear light on that decode. The decoder's own exposure isn't quite a gain: on the Leica M11 test photo a match from one decode was up to a tenth of a stop off when rendered with the slider's Exposure. So the search runs twice, the second time on a decode at the first one's result, which brings both test photos within 0.006 of the preview's middle tones (on a 0 to 1 scale). On the Leica M11 photo it takes about 3 seconds, most of it the two decodes. On the test photos, in stops:

  | Photo | No film | Kodak Portra 400 | Fujifilm Pro 400H |
  | --- | --- | --- | --- |
  | Leica M11 DNG (L1000725) | −0.09 | +0.24 | +0.37 |
  | iPhone DNG (IMG_5618) | −0.05 | +0.02 | +0.04 |
  | `Tests/ProofKitTests/Samples/sample.jpg` | about 0 | +0.41 | |

- Camera matches the photo through its film, so choosing another stock while Auto is on Camera matches again, in the same Undo step as the stock (`EditRecipe.metering(onChoosing:)`). The other patterns meter the light before the film and don't change with the stock. Choosing a stock with Auto off still turns Auto on Center-weighted where decision 0068 says. The stocks' previews don't show each stock's own camera match, which would take a match per stock.
- One metering runs at a time (`LatestRequestRunner`). A stock chosen while one runs is metered once it finishes, and of several chosen meanwhile only the last, so stepping through stocks ends with the Exposure for the stock the person stopped on. This changes decision 0068 for every pattern: a result dropped because another stock was chosen is metered again for that stock, as long as the Exposure is still the one it measured from. A result dropped by Undo back to no film or by the person's own Exposure still leaves things as they are.
- `basic.metering` saves `camera`. Versions before this one read it as Auto off and keep the Exposure it set, as decision 0068 planned, so the edit renders the same in both. `processVersion` stays at 5.
- iPhone has no Metering menu (decision 0068), so Camera can't be chosen there. An edit made on the Mac with Camera keeps it on iPhone, and choosing another stock there matches again.

## Consequences
- A film no longer has to leave a photo much brighter or darker than the camera showed it; the person sees the Exposure that does it and can change it.
- Photos exposed for the highlights, such as a lit subject on a dark ground, can come out brighter than intended, since the match reads the camera's average rendering. The person can choose another pattern, change Exposure or undo.
- It matches brightness only, not the camera's color or tone curve.
- Choosing a stock with Auto on Camera costs two small decodes and about thirty renders at 256 pixels.
