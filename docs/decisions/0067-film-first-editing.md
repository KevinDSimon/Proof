# 0067. Film-first editing

Date: 2026-12-02
Status: Accepted

## Context
Issue #388 makes the film and the exposure where editing starts, with the other tools one step away, under Fine-tune. The film stage (decision 0065) printed every stock on Kodak Portra Endura, and on the Mac the film was a pop-up in the Film card. The issue left four questions to settle before building.

## Decision
- On iPhone, Edit opens on the Film sheet. It shows None and each stock as a small preview of the photo in a row that scrolls sideways, then Exposure and Temperature, and with a film chosen, a Grain switch. Temperature is there because white balance is the fix most photos still need once a film is chosen. The Grain switch turns the film's own grain off (0%) or back to the stock's (100%); Fine-tune › Finish sets other amounts. The sheet's compact height is 300 points, so the films and Exposure show without raising it. Its Reset goes back to None and resets Exposure and Temperature.
- The iPhone editor's bottom toolbar has three buttons: Film, Fine-tune and Crop. Fine-tune is a menu of Light, Color, Finish and Looks, each opening its sheet as before (decision 0054). Crop stays a mode of its own rather than part of the first screen: it isn't a look.
- The Mac and iPad keep every tool, since the Mac is where detailed editing happens (decision 0051).
- Amended 2026-12-02: the Mac and iPad inspector is split by a segmented control below the Histogram, Film and Fine-tune, named as on iPhone. Film holds the stock picker, Exposure, and the film's own Grain and Halation. Fine-tune holds every other card as it is today, Basic with Exposure included, so Exposure is in both, writing the same value. Both segments edit the same photo: Fine-tune adjustments sit on top of the film. A photo starts with no film. The inspector opens on Film for a photo with no edits and on Fine-tune for one edited without a film. The picker groups the stocks (Color, Cine, Slide, Black & White) with a segmented control and shows one group as preview tiles, None first, so only that group's previews are made. Looks moves below the color cards, since the films are the built-in starting points.
- The previews are made by `FilmPreviews` in `ProofUI`, at 240 pixels on the long edge, from the edit without its film. The film stage sits before tone, so a stock can't be added to a finished preview as a look is; instead `RAWRenderer.thumbnails(of:recipes:)` decodes the file once and runs the rest of the pipeline once per stock. On the Mac the six previews of a 60 MP photo take about 2 seconds, against 12 seconds rendered one at a time, and match a single thumbnail to within 1 of 255. They're kept while only the stock changes.
- Every stock still prints on Kodak Portra Endura, as in decision 0065. A choice of paper was built for this issue and left out, since #393 settles on one paper per stock; it would have added 39 MB of print tables. The recipe is unchanged, so `processVersion` stays at 5.

## Consequences
- Most photos can be finished on iPhone in the Film sheet. Exposure and Temperature are in two places on iPhone, the Film sheet and Light or Color, writing the same values.
- The LUT scope decision of no built-in looks stands: the films are the built-in looks, and Looks stays for the person's own LUTs, under Fine-tune.
