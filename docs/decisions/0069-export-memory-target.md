# 0069. A memory target for the export context

Date: 2026-12-02
Status: Accepted. Amended by 0083, which bakes the whole-photo maps for exports on iPad and iPhone, and below (#413).

## Context
Issue #392: a full-size JPEG export of a 60 MP Leica DNG with Exposure, a custom white balance, Contrast, Shadows, Dehaze and a film took 80–130 s, while the same photo with any one or two of those adjustments took about 5 s.

The export already renders into one texture and caches intermediates (decision 0043). But Core Image also limits the intermediates one render may hold, to 256 MB by default. This edit needs about 1.5 GB at full size, so Core Image split the render into about 128 parts of 596×792 pixels. Dehaze measures the haze on a 320-pixel map of the whole photo, and each part built that map again from the full-size image, with its maximum, average and blurs. Simpler edits stay under the limit and render in a few large parts.

Two fixes were considered:

- Raise the limit with the context's `memoryTarget` option. With a target, Core Image no longer splits a render that needs more than the target: it fails it ("memory requirement … too big").
- Render the small whole-photo maps of Dehaze, Highlights and Shadows and Clarity once before the full-size pass, and feed them in as images. This would help iPad and iPhone too, but changes how three stages are built for every render, and may change pixels slightly.

## Decision
- On the Mac, the export context may hold up to a quarter of the Mac's memory in intermediates, at most 4 GB: 4 GB on a Mac with 16 GB or more, 2 GB on one with 8 GB.
- When Core Image fails a render because it needs more than that, the export renders it again with a context without a target, which splits it into parts as before. Such an edit exports as slowly as it did, but it still exports.
- iPad and iPhone keep Core Image's default. An app there is ended by the system with far less memory than a Mac has, and a full-size export already takes most of what it may use (decision 0053).
- `processVersion` stays the same. Rendering in one pass instead of in parts changes no pixel by more than one level out of 255, and only about 1 value in 23,000, along the seams of the parts; tiled and whole renders are held to the same tolerance since #236.

## Consequences
- The edit in #392 exports at full size in about 5 s on an M-series Mac instead of 78 s. The process's peak footprint during the export stayed about the same (5.1 GB with the target, 5.6 GB without it, as `FootprintSampler` measures it, GPU memory included).
- On iPad and iPhone, a full-size export of such an edit is still slow. Rendering the whole-photo maps once before the full-size pass is the fix there, if it's needed.
- `DNGTimingTests` times the export of the edit from #392 and checks that it takes under 20 s, and compares its pixels with the render in parts. Both run with `PROOF_SAMPLE_DNG` and `PROOF_TIMING`.

## Amendment (#413)
- The export renders again in parts only when Core Image refuses the render for memory: error 5 in the `CIContextRenderDestination` domain, "memory requirement … too big" (`RAWRenderer.isMemoryRefusal`). Apple doesn't document the code; it was read from the refusal on the sample photo. Any other error surfaces at once instead of after a second, slower render.
- The comparison of one pass with parts now covers full-size 16-bit TIFF as well as JPEG. On the sample photo with the edit from #392, TIFF values differ by at most 42 of 65,535, less than one level at 8 bits; JPEG values by at most 1. The test allows one 8-bit level for each.
