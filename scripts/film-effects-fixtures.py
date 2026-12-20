"""Writes the fixtures FilmEffectsTests compares Proof's film halation and grain against
(decision 0066): spektrafilm's own halation and grain, run on the same test images.

Halation: a small bright light on a gray background, as exposure on the film, through
spektrafilm's apply_halation_um; the fixture keeps the row through the light's center.
Grain: patches of even density, from fog to the shoulder, through spektrafilm's
apply_grain with its sublayers; the fixture keeps each patch's grain RMS per channel.
"grain" is spektrafilm 0.3.4's, the same for every stock; "stockGrain" is each stock's
own, from the grain commit scripts/film-grain.py bakes from, run in a second process.
A black-and-white stock (#391) has one channel; its RMS is repeated in all three, and
its fourth sublayer takes the finest grain size, as scripts/film-bake-bw.py bakes it.

Run by scripts/bake-film-tables.sh's environment:
  build/film-bake/venv/bin/python -I scripts/film-effects-fixtures.py OUT.json GRAIN_SRC
  GRAIN_SRC is the src folder of the spektrafilm checkout at the grain commit.
"""

import json
import subprocess
import sys

import numpy as np

from spektrafilm.model.diffusion import apply_halation_um
from spektrafilm.model.grain import apply_grain
from spektrafilm.runtime.params_builder import digest_params, init_params

STOCKS = ["kodak_portra_400", "kodak_gold_200"]
# CineStill 800T has no antihalation layer, so its halation is the strongest of the stocks.
HALATION_STOCKS = STOCKS + ["cinestill_800t"]
# New stocks go at the end: the draws are seeded once, so earlier stocks keep their fixtures.
STOCK_GRAIN_STOCKS = ["kodak_portra_160", "kodak_portra_400", "kodak_gold_200",
                      "kodak_portra_800", "kodak_ultramax_400", "fujifilm_pro_400h", "fujifilm_c200",
                      "kodak_vision3_50d", "kodak_vision3_250d", "kodak_vision3_500t", "cinestill_800t",
                      "kodak_trix400_d76_8min", "ilford_hp5_plus", "ilford_delta_3200", "fujifilm_acros_100_ii",
                      "fujifilm_velvia_50", "fujifilm_provia_100f", "kodak_ektachrome_100", "kodak_kodachrome_64",
                      "ilford_fp4_plus", "kodak_tmax_100", "kodak_tmax_400", "kodak_tmax_p3200"]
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


def grain_rms(stock):
    """Each patch's grain RMS per channel, [pixel size][density][channel], from whichever
    spektrafilm is imported."""
    params = digest_params(init_params(film_profile=stock))
    data = params.film.data
    curves = np.asarray(data.density_curves)
    curves = curves - np.nanmin(curves, axis=0)
    channels = curves.shape[1]
    grain = params.film_render.grain
    layers = np.asarray(data.density_curves_layers).shape[1]
    # Only the grain commit has sublayer scales; 0.3.4's grain, for "grain", has none.
    if hasattr(grain, "particle_scale_sublayers"):
        scales = list(grain.particle_scale_sublayers)
        grain.particle_scale_sublayers = tuple(scales[min(i, len(scales) - 1)] for i in range(max(layers, len(scales))))
    rms = []
    for pixel in GRAIN_PIXEL_UM:
        per_density = []
        for density in GRAIN_DENSITIES:
            patch = np.full((GRAIN_PATCH, GRAIN_PATCH, channels), density, dtype=float)
            grained = apply_grain(patch.copy(), pixel, grain, curves,
                                  data.density_curves_layers, params.film.info.type)
            inner = grained[8:-8, 8:-8]
            std = inner.reshape(-1, channels).std(axis=0).round(6).tolist()
            per_density.append(std * 3 if channels == 1 else std)
        rms.append(per_density)
    return rms


def main(out, grain_source):
    fixtures = {"halation": {"size": HALATION_SIZE, "pixelMicrometers": HALATION_PIXEL_UM,
                             "background": 0.18, "light": 50.0, "lightRadius": 3, "stocks": {}},
                "grain": {"pixelMicrometers": GRAIN_PIXEL_UM, "densities": GRAIN_DENSITIES, "stocks": {}}}
    for stock in HALATION_STOCKS:
        params = digest_params(init_params(film_profile=stock))
        h = params.film_render.halation
        row = apply_halation_um(halation_input(), h, HALATION_PIXEL_UM)[HALATION_SIZE // 2]
        fixtures["halation"]["stocks"][stock] = row.round(6).tolist()
    for stock in STOCKS:
        fixtures["grain"]["stocks"][stock] = grain_rms(stock)
    stock_grain = subprocess.run([sys.executable, "-I", __file__, "--stock-grain", grain_source],
                                 check=True, capture_output=True, text=True).stdout
    fixtures["stockGrain"] = {"pixelMicrometers": GRAIN_PIXEL_UM, "densities": GRAIN_DENSITIES,
                              "stocks": json.loads(stock_grain)}
    with open(out, "w") as f:
        json.dump(fixtures, f, separators=(",", ":"))
        f.write("\n")


def print_stock_grain(source):
    # Runs before the module's spektrafilm imports are used, so put the grain commit first.
    sys.path.insert(0, source)
    for name in [m for m in sys.modules if m.startswith("spektrafilm")]:
        del sys.modules[name]
    global apply_grain, digest_params, init_params
    from spektrafilm.model.grain import apply_grain
    from spektrafilm.runtime.params_builder import digest_params, init_params
    np.random.seed(0)
    print(json.dumps({stock: grain_rms(stock) for stock in STOCK_GRAIN_STOCKS}, separators=(",", ":")))


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--stock-grain":
        print_stock_grain(sys.argv[2])
    elif len(sys.argv) == 3:
        main(*sys.argv[1:])
    else:
        sys.exit(__doc__)
