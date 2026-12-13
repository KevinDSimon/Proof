# 0093. With a film, each layer's Exposure and White Balance act before the film

Date: 2026-12-13
Status: Accepted

## Context
From process version 11 the global Exposure, White Balance, Highlights, Shadows and Dehaze change the light before the film (decision 0092). A layer's adjustments still changed the finished print. A layer's Exposure −1 on a bright sky darkened what the film had already rolled off, and the sky turned flat gray; the global slider brings back its blue and texture instead.

Luminance and color range masks measured the photo as the layers start, which with a film is the print. Before the film there is no print yet, so moving a layer's Exposure there meant either developing the photo through the film twice, once to measure it, or measuring the light before the film. Side-by-side sheets through Proof's renderer (L1001014, L1000725 and IMG_5618 through Portra 400, Gold 200 and Ektar 100) compared both, and a layer's Highlights and Shadows before and after the film, before this was settled.

## Decision
- **A layer's Exposure, Temperature and Tint act on the light before the film,** with a film, from process version 12, in the same place as the global sliders: after the diffusion filter, halation and bloom, and after the global Highlights, Shadows and Dehaze. Each layer is blended in by its mask there, in order, as on the print.
- **The rest of the layer stays on the print.** A layer's Highlights, Shadows and Dehaze stay after the film with its Contrast, Whites, Blacks, Texture, Clarity and Saturation. Before the film they would act on light that is darker or brighter than what the print shows.
- **Range masks measure the light before the film.** Luminance and color ranges measure the photo after the global adjustments that come before the film and before any layer. So does a color picked for a color range (`RAWRenderer.maskColor`). The film runs once a render, as before. The light is measured with the same Oklab lightness as the print, so the sliders keep their scale: middle gray reads the same, and light past white counts as white. A range picked on such a photo covers a somewhat different area than on the print; in the dusk valley at Half Dome, shadows 0 to 30 leave out the dome, which the print counted.
- **No strength factor.** One stop on a layer is one stop of light, like the global Exposure. How much it shows depends on where the area sits on the film's curve: measured inside each mask on Portra 400, +1 added 1.4 stops to midtone rocks, 0.7 to a dark valley and −1 took 0.4 off a bright sky, against 1 stop without a film. No single factor matched all three, and one large enough for the sky would make every step coarse in the midtones. Temperature behaves the same way.
- **Process version 12.** Film edits saved at 11 or earlier keep their layers on the print, measured on the print, and render as they did. Choosing a film for a photo without one brings its edit to 12. Without a film, 11 and 12 render the same.

## Consequences
- A layer darkening a bright sky keeps its blue and texture, as the global sliders do, but darkens it less than without a film; larger values are needed in the film's shoulder and toe.
- A layer's Highlights and Shadows act on the print while the global ones act before the film, so with a film the same value can look different in a layer.
- A drag on a layer's Exposure or Temperature runs the film on the canvas each frame, as a drag of the global sliders does.
