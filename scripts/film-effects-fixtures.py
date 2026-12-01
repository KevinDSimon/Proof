"""Writes the fixtures FilmEffectsTests compares Proof's film halation and grain against
(decision 0066): spektrafilm's own halation and grain, run on the same test images.

Halation: a small bright light on a gray background, as exposure on the film, through
spektrafilm's apply_halation_um; the fixture keeps the row through the light's center.
Grain: patches of even density, from fog to the shoulder, through spektrafilm's
apply_grain with its sublayers; the fixture keeps each patch's grain RMS per channel.

Run by scripts/bake-film-tables.sh's environment:
  build/film-bake/venv/bin/python -I scripts/film-effects-fixtures.py OUT.json
"""

import json
import sys

import numpy as np

from spektrafilm.model.diffusion import apply_halation_um
from spektrafilm.model.grain import apply_grain
from spektrafilm.runtime.params_builder import digest_params, init_params

STOCKS = ["kodak_portra_400", "kodak_gold_200"]
HALATION_SIZE = 201
HALATION_PIXEL_UM = 10.0
GRAIN_PIXEL_UM = [3.5, 10.0]
GRAIN_DENSITIES = [0.0, 0.1, 0.25, 0.5, 0.8, 1.2, 1.6]
GRAIN_PATCH = 160


def halation_input():
    y, x = np.mgrid[:HALATION_SIZE, :HALATION_SIZE] - HALATION_SIZE // 2
    raw = np.full((HALATION_SIZE, HALATION_SIZE, 3), 0.18)
    raw[np.hypot(x, y) <= 3] = 50.0
    return raw


def main(out):
    fixtures = {"halation": {"size": HALATION_SIZE, "pixelMicrometers": HALATION_PIXEL_UM,
                             "background": 0.18, "light": 50.0, "lightRadius": 3, "stocks": {}},
                "grain": {"pixelMicrometers": GRAIN_PIXEL_UM, "densities": GRAIN_DENSITIES, "stocks": {}}}
    for stock in STOCKS:
        params = digest_params(init_params(film_profile=stock))
        h = params.film_render.halation
        row = apply_halation_um(halation_input(), h, HALATION_PIXEL_UM)[HALATION_SIZE // 2]
        fixtures["halation"]["stocks"][stock] = row.round(6).tolist()

        data = params.film.data
        curves = np.asarray(data.density_curves)
        curves = curves - np.nanmin(curves, axis=0)
        rms = []
        for pixel in GRAIN_PIXEL_UM:
            per_density = []
            for density in GRAIN_DENSITIES:
                patch = np.full((GRAIN_PATCH, GRAIN_PATCH, 3), density, dtype=float)
                grained = apply_grain(patch.copy(), pixel, params.film_render.grain, curves,
                                      data.density_curves_layers, params.film.info.type)
                inner = grained[8:-8, 8:-8]
                per_density.append(inner.reshape(-1, 3).std(axis=0).round(6).tolist())
            rms.append(per_density)
        fixtures["grain"]["stocks"][stock] = rms
    with open(out, "w") as f:
        json.dump(fixtures, f, separators=(",", ":"))
        f.write("\n")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
