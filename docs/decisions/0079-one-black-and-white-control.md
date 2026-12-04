# 0079. One Black & White control in Color

Date: 2026-12-04
Status: Accepted. Supersedes the filter menu and mix sliders in 0027, the filters' place in 0074 and the hidden switch in 0077.

## Context
Black and white had two homes with two sets of filters. Without a film, the Basic card's Treatment switch, below Dehaze, turned on a filter menu (No Filter, Yellow, Orange, Red, Green) and Red, Green and Blue mix sliders (decision 0027). With a film the switch was hidden (decision 0077), and a black-and-white stock showed its five glass filters as swatches in the Looks card (decision 0074). A filter decides which colors become light or dark grays, so it belongs with color, not in the film picker. Issue #468 asks for one control.

## Decision
- The Color | Black & White switch heads a Color section in the Basic card on the Mac and iPad, under Presence, and the top of the iPhone Color sheet. It always shows, with or without a film.
- Black & White shows the filters, None, Green, Yellow-green, Yellow, Orange and Red, the same in every case (`BlackAndWhiteFilterPicker`). They are a 3 × 2 grid of tiles filled a step lighter than the card, each with the glass's color as a small circle above its name and no description; the chosen one is a step lighter again with the selection outline. They were first a row of small swatches with a line on what the chosen filter does, and became tiles with #475, as #468 asked. The filter menu and the mix sliders are gone, as decision 0077 cut other fine-tuning. An edit whose mix matches no swatch keeps rendering it and still shows its three sliders, so it can be changed or reset; choosing a swatch replaces it.
- Without a film the swatches set the black-and-white mix. Yellow-green, (−10, 15, −15), joins the mix presets so the row matches the film one. The other presets keep their values, so no edit reads or renders differently.
- With a black-and-white stock the switch reads Black & White and the swatches set `film.filter`, the Hoya glass in the stock's tables. The swatches leave the Looks card and the iPhone Looks sheet.
- With a color, cine or slide stock, Black & White switches to the black-and-white stock closest in speed, so the grain stays about the same (`FilmStock.nearestBlackAndWhite`): Acros 100 II up to ISO 200, Tri-X 400 from 250 to 500, Delta 3200 from 800. The grain and halation amounts and the filter carry over. The new stock is metered as choosing it in the Looks card would be.
- The film saves the stock it came from in `film.colorStock`, so Color returns to it after Proof is reopened. Choosing another black-and-white stock keeps it; choosing a color stock clears it. With none saved, as for a photo that started on Tri-X, Color removes the film. The filter stays on the color stock, where it doesn't render, so it carries over the next time.
- An older edit with a color film and the Treatment on keeps rendering as it did; its switch reads Black & White, and Color turns the Treatment off.
- Copy Settings: the mix is copied with Treatment and the stock's filter with Film, as before. The filter gets no item of its own, since it means nothing without the treatment or stock it belongs to.
- No saved edit renders differently. `processVersion` and the reference renders stay as they are.

This supersedes the filter menu and mix sliders in decision 0027, the Looks card placement of the filters in decision 0074, and decision 0077's rule that hides the switch with a film.

## Consequences
- Black and white is one choice in one place, and choosing it on a color film no longer grades the photo twice: it changes the stock.
- A mix between the presets can't be made on new edits.
- `colorStock` is never rendered, so adding it needed no process version; it is optional, and older edits read without it.
