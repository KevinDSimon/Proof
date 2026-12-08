# 0083. Whole-photo maps baked once for exports on iPad and iPhone

Date: 2026-12-05
Status: Accepted. Amends 0069.

## Context
Issue #413. Highlights and Shadows, Clarity and Dehaze each measure the photo on a small map of all of it: a 96-pixel area map, a 320-pixel area map, and Dehaze's 320-pixel haze map with the haze's color, its average. Decision 0069 gave the Mac's export context a memory target, so Core Image renders a full-size export in one pass. iPad and iPhone keep Core Image's default limit, so it splits such an export into parts, and each part built every map again from the whole photo above it, RAW decode included.

Measured on a 16 GB M-series Mac, with the export context set as on iPhone (no memory target), full-size JPEG:

| Edit | Before | After |
|---|---|---|
| The tone edit from #392, on the Leica M11 sample | 88–108 s | 6 s |
| A Leica M11 DNG with Tri-X (grain and halation), Contrast, Highlights, Clarity 30, Dehaze 20, Shadows 30 | 9 min | 15–18 s |

Before, Core Image's log showed the RAW decoder's tiles covering 23 gigapixels for the tone edit, about 100 times the photo; after, 0.5 gigapixels.

## Decision
- On iPad and iPhone, `RAWRenderer.export` renders each of those maps once into a small texture before the full-size render (`MapBaker`), and the stages read the texture. Mask layers with those sliders bake theirs too. The canvas and thumbnails don't bake.
- The Mac doesn't bake. Its export renders in one pass already, and a bake renders everything above the map once more: an edit with a film exported 2–4 times slower. With the Mac's memory target set, the export is byte-identical to before.
- Maps are baked in full floats. Half floats, a full-float context, and baking any one map alone all gave the same small shift, so it comes from working a map out on its own rather than inside the one render, not from one map or its precision.
- `processVersion` stays the same, a deliberate exception to the rule that a change to how a saved edit renders bumps it. Only iPad and iPhone exports change. On the tone edit, no value moves by more than 1 level of 255. On the film edit, about two-thirds of values move by 1 or 2 and 0.01% by 7 or more, up to 90. Those outliers aren't new: before this change the same edit's iPhone and Mac exports already differed by up to 85 in 0.01% of values. A bump would have left every saved edit with the 9-minute export. Chosen on 2026-12-05.

## Consequences
- An iPhone export of an edit with these sliders takes about as long as one without them.
- iPhone and Mac exports of the same edit still differ by a level or two in places, and by more in a few pixels, as they did before.
- `PhotoExportTests` checks that a baked export matches a one-pass export within 2 levels on the committed JPEG sample. The film-edit numbers above were measured once and aren't a test.

## Amendment, 2026-12-08: zoomed regions
Issue #413 (from #282). A zoomed region also bakes the maps, on every platform, and keeps them for the next region of the same edit at the same scale. Before, a region at 100% built them from the whole photo at full size for each pan, 2–8 s on an M2 with the Leica M11 sample; with the maps kept, a pan takes about 160 ms after the first region. The canvas's render of the whole photo still doesn't bake, so exports and saved edits render as before and `processVersion` stays the same. Regions with Clarity 30, Dehaze 20, Shadows 30 and Highlights −30 match the full-resolution render to within 1 level on the sample.
