# 0085. Stroke sources, smoothed strokes and healing from the edge

Date: 2026-12-05
Status: Accepted. Amends 0039 and 0047.

## Context
Issue #494. A wide brush stroke over an object in a night sky healed to a pale copy of the object's shape, and its outline showed spikes while it was painted. Three things caused it:
- `SpotRemoval.bestOffset` tried the stroke moved 2.4 and 3.4 radii in 16 directions. Moved along its own length or at a slant, a stroke covers part of itself. Only the inside's roughness was meant to rule that out, and on a smooth subject it doesn't, so the source copied part of what was being removed back over it.
- A stroke took a point every 2 points on screen, so it kept every small shake of the hand. Stroked at the spot's full width, the tight turns left fragments of their joins as spikes on the outline.
- Heal matched brightness to everything outside the spot, out to a few radii, blurred by one radius. A glow around the removed object counted in that, so the fill came out lighter than the sky beside it.

## Decision
- A stroke's source candidates are the stroke moved 2.4, 3.4, 4.6 and 6 radii in 16 directions, and any candidate whose path comes within 2.2 radii of the stroke's is left out, so the source and the stroke never share a pixel. The photo is measured out to 8 radii around a stroke. A circle keeps its 32 candidates, which never cover the circle. When no candidate is clear, the source stays beside the stroke, where it is placed when the stroke ends.
- When a stroke ends, its path is smoothed (`Spot.smoothed`): its points are taken in runs that reach half a radius from the last point kept, each run is kept as its average, and the points between the ends then move twice halfway to the middle of their neighbors. The first and last points stay where they were. The stroke is saved smoothed, so what renders is what was shown. While it is painted, the outline shows the line smoothed the same way; a finished stroke's outline averages runs a quarter of a radius long and doesn't move them, so a stroke saved before this shows where it renders.
- From process version 9, Heal matches to a band beyond the spot's edge, a quarter of the radius wide and at least two pixels, fading in over a pixel at the edge and out over a pixel beyond the band, for circles and strokes alike. It is still blurred by one radius, which carries the band smoothly into the middle of the spot. The ratio's floor drops from 1e-4 to 1e-6, since the thin band blurs to a small share of each value in the middle of a large spot, and a night sky's values would otherwise sit near the floor.
- An edit at process version 8 that has no spots moves to 9 when its first spot is added, since 9 differs from 8 only in how spots heal. An edit at 8 with spots, or at an earlier version, keeps its version, and its spots heal as they did.

## Consequences
- Saved edits render as before: an edit at 8 heals from everything around each spot, and the reference renders `spots-version-8` and `spot-stroke-version-8` keep that. `spots` and `spot-stroke`, at 9, changed by up to 14 steps of 255.
- A strong edge right at a spot's border, within the band, still carries into the fill, more than it did when it was averaged with a wider area.
- Smoothing cuts a little inside a tight curve painted with a wide brush, by a small share of the radius.
- A stroke too wide for any clear candidate within 6 radii, such as a scribble over a large area, takes from beside itself and may cover part of itself; moving the source fixes it.
