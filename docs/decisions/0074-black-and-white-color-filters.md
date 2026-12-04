# 0074. Color filters for black-and-white film

Date: 2026-12-03
Status: Accepted; the filters' place in the Looks card is superseded by [0079](0079-one-black-and-white-control.md)

## Context
Photographers put a colored filter on the lens to change how black-and-white film renders colors as grays: a red filter turns a blue sky near black and brings out clouds, a green one lightens foliage. Issue #398 asks for Green, Yellow-green, Yellow, Orange and Red for the black-and-white stocks (decision 0070), hidden for color and slide film.

spektrafilm's experimental branch at commit 28bf883, which bakes the black-and-white stocks, has a camera taking filter (`camera.color_filter`): it multiplies the film's spectral sensitivity by the glass's measured transmittance, with no renormalization. Its library holds Hoya's X1, X0, Y2, YA3 and R1 (`data/filters/colored/hoya/`). Negs offers the same five from the same data (`crates/spektrafilm-core/src/color_filters.rs`), names YA3 Orange, as Hoya sells it, and lets its auto exposure make up the light the filter takes.

## Decision
- A filter changes only the exposure, so each black-and-white stock gets one more expose table per filter, `<film>@28bf883.<key>.expose.filmtable`, where the key is spektrafilm's (`hoya_x1`, `hoya_x0`, `hoya_y2`, `hoya_ya3`, `hoya_r1`). The develop and print tables and the `.film.json` are shared. Each is 33 points, about 0.2 MB; the 20 add about 4.3 MB.
- `scripts/film-bake-bw.py` bakes them with the same pipeline as the open film, with `camera.color_filter` set, and codes them on the open film's log exposure wire so they fit the shared develop table. Under 1% of a filtered table's points fall below the wire, against 0.3% for the open film; they are dark saturated colors the filter takes nearly all the light from, and print as the film's base. Above it, only the Red filter on Acros 100 II and Delta 3200 reaches the wire's top, for reds about 10 stops over white, which print as the paper's white either way.
- The exposure opens up by the filter factor: the bake measures middle gray through the filtered and the open film and sets `camera.exposure_compensation_ev` to the difference, as a photographer opens up for a filter. Grays then print as they did without it, within 3 of 255 after the 33-point table, and the Curve card's film line (#400) is the same with or without a filter. The factors come from each film's own sensitivity: Red takes 2.3 stops on Acros 100 II, 3.2 on Tri-X 400, 3.6 on Delta 3200 and 4.1 on HP5 Plus, and Yellow 0.5 to 1.5 stops. Proof doesn't use spektrafilm's auto exposure, which meters each photo and is off in the LUT bake, so the factor is fixed per stock and filter.
- The recipe saves the filter in the film, `film.filter`, by spektrafilm's key, so the saved name says which glass it is if other makers' filters are added. It is missing for none. Edits saved before it have none and render as they did, so `processVersion` stays 6 and no reference render changes. A filter this Proof has no table for, an unknown key or a filter on a color stock, is kept and renders as no filter.
- A film with a filter renders through the split tables even with its grain and halation at 0, since a filter has only an expose table. The split prints within about 1 of 255 of the single table (decision 0066).
- Choosing another black-and-white stock keeps the filter; choosing a color, cine or slide stock drops it. The Film previews of the black-and-white stocks show the chosen filter.
- The Film card shows the filters below the stock previews while the film is a black-and-white stock, and hides them otherwise. They are a row of named swatches, None first and then green to red, as Negs orders them, each a circle of the glass's color on white paper in daylight, worked out from the same transmittances as Negs' `glass_srgb`. These colors show what the filter is, as the Selective Color ranges' dots do, and aren't interface color. The chosen swatch has the selection outline, and a line below says what the chosen filter does. Copy Settings copies the filter with the film, under Film.
- The iPhone Film sheet shows the same row below the stocks when a black-and-white stock is chosen. Six swatches fit across the sheet, with Yellow-green on two lines, and each is a full-height tap target.

## Consequences
- The filters render as spektrafilm simulates Hoya's glass, at a cost of one more table read for a filtered film.
- The swatch colors are fixed in `FilmFilter.swatch`; a new filter needs its color worked out the same way.
- Filters for color film, which shift its colors rather than its grays, and other makers' filters aren't covered. Filters for a stock baked at a later version need that version's expose tables.
