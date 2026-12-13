# 0092. With a film, scene adjustments act before the film

Date: 2026-12-13
Status: Accepted

## Context
The film stage (decision 0065) prints every color stock on a paper with a steep toe: two stops under middle gray prints at about 0.14 (sRGB) where it is 0.23 without a film. In a high-contrast scene, such as a lighthouse in late sun (L1001014.DNG), the rocks fall on that toe and print dark and heavy. Highlights, Shadows and Dehaze ran after the film, on the print, so Shadows could only brighten shadows the paper had already crushed, and they came out flat and gray. Highlights darkened a sky the film had already rolled off, and turned it gray.

A prototype in spektrafilm lifted the shadows before the film instead. The rocks opened up with their texture and the photo still read as film. Raising Exposure by a stop washed the sky out, and a softer paper barely changed the photo.

## Decision
- **The split follows the darkroom.** What changes the light in the scene comes before the film; what would be done in the darkroom or the scanner comes after it. With a film, Highlights, Shadows and Dehaze now act on the light before the film, with Exposure and White Balance, which already did. Contrast, Whites, Blacks, the Tone Curve, Texture, Clarity, the color sliders, Black & White, sharpening, the crop, the vignette and grain stay after it. Before the film these would fight the film's own curve or shift hues through its dyes, and stop doing what their names say.
- **Right before the film.** They follow the diffusion filter, halation and bloom, so a slider drag doesn't make the diffusion filter's spread again. Darkening the highlights still dims the glow around them.
- **Highlights is 1.75 times as strong before the film.** The film's shoulder flattens the bright tones Highlights darkens, so at the same strength −50 darkened a sky about half as much in print as without a film, and a value would look different once a film was added or taken away. At 1.75 times it matches within about 0.05 stops on the lighthouse and on a bright seaside portrait; sunlit clouds deep in the shoulder, as at Half Dome, still move less. Shadows comes out about as strong with a film as without, so it is unchanged.
- **Process version 11.** Film edits saved at 10 or earlier keep the earlier order and render as they did. Choosing a film for a photo without one brings its edit to 11, as for the other film changes. Photos without a film render the same at 10 and 11.
- **Layers wait.** Each layer's Exposure and Temperature belong before the film too, but luminance and color range masks measure the finished print, so moving them needs its own decision (#567).

## Consequences
- Lifted shadows keep their color as well as their texture: film shows color fully on the middle of its curve and drains it near the toe. In a dusk scene lit by blue skylight, lifted shadows come out bluer than in the earlier order. A neutral gray stays neutral through Portra 400, Gold 200 and Ektar 100 from 6 stops under to 4 over middle gray, within ΔE 2, so this is the scene's color, not a cast the film adds.
- Auto Tone's Highlights and Shadows are worked out as before, so with a film they now act before it.
- Until #567, a layer's Highlights and Shadows act on the print while the global sliders act before the film, so the same value can look different in a layer.
