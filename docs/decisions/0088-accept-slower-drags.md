# 0088. Slower slider drags are accepted for now

Date: 2026-12-07
Status: Accepted. To be revisited in #510.

## Context
Since Proof sharpens itself (decision 0075), slider drags at full-screen size are slower, and the timing run fails five checks. On a 16 GB M2 with a 60 MP Leica DNG at 3456×2234, an exposure drag went from about 18 ms to 32 without a filter and from about 80 ms to 130 under a diffusion filter, with stalls of a second or more under CineBloom. Each half of decision 0075 is enough to cause it: the `.dng` decoders are slow at `sharpnessAmount` 0, and Proof's sharpening stage adds time under a diffusion filter. The decoders sharpen at full strength at any amount above 0, so they have no fast way to be off.

Using the decoder's sharpening while a slider is dragged, and Proof's on release, was tried. Changing `sharpnessAmount` makes Core Image decode the RAW again with a `.dng` decoder, which took 1.4 to 2 s at the start of each drag and again on release.

## Decision
The canvas keeps matching the export at all times, and the slower drags are accepted. The timing checks keep their budgets, so the five failures stay visible.

## Consequences
- A timing run fails until #510 is done. CONTRIBUTING.md lists the five checks, so another failure isn't mistaken for them.
- A check that takes the best frame of a round doesn't see a stall at the start or end of a drag. A change to how drags render has to time those frames too.
