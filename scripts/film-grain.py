"""Adds a stock's own grain to its <film>@<version>.film.json (decision 0066).

spektrafilm 0.3.4, which the tables are baked from, gives every stock the same grain.
A later commit on its experimental branch sets each stock's grain from its RMS
granularity (data/presets/grain.toml), sizes the grains so the film reaches that
granularity (model/grain.py), and gives the grain a crisper texture. This runs that
commit's code for the grain alone and writes it as "stockGrain"; the tables, halation
and the 0.3.4 "grain" stay as they were baked.

Usage: python -I scripts/film-grain.py FILM FILM_JSON SPEKTRAFILM_SRC
  SPEKTRAFILM_SRC is the src folder of a spektrafilm checkout at the grain commit.
"""

import json
import sys

import numpy as np


def stock_grain(film):
    from spektrafilm.model.grain import _layer_grain_params
    from spektrafilm.runtime.params_builder import digest_params, init_params

    params = digest_params(init_params(film_profile=film))
    g = params.film_render.grain
    layers = np.asarray(params.film.data.density_curves_layers)
    scales = list(g.particle_scale_sublayers)[:layers.shape[1]]
    layer_max = np.nanmax(layers, axis=0)
    # At a 1 µm pixel, grains per pixel is each layer's share of the density over its grains' area.
    _, _, _, per_pixel = _layer_grain_params(layer_max, g.density_min, g.rms_granularity, scales,
                                             g.uniformity, 3, 1.0, density_curves_layers=layers)
    share = layer_max / layer_max.sum(axis=0)[None, :]
    coarsest = (share / per_pixel)[0] / scales[0]
    return {
        "rmsGranularity": list(g.rms_granularity),
        # [channel]: the area of a grain in the coarsest layer, in µm².
        "particleAreaSquareMicrometers": coarsest.round(6).tolist(),
        "particleScaleLayers": scales,
        "densityMin": list(g.density_min),
        "uniformity": list(g.uniformity),
        "blurPixels": g.blur,
        "dyeCloudBlur": g.blur_dye_clouds_um,
        "sharpenSigmaPixels": g.mult_usm_sigma,
        "sharpenAmount": g.mult_usm_amount,
    }


def main(film, path, source):
    sys.path.insert(0, source)
    with open(path) as f:
        data = json.load(f)
    data["stockGrain"] = stock_grain(film)
    with open(path, "w") as f:
        json.dump(data, f, separators=(",", ":"))
        f.write("\n")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
