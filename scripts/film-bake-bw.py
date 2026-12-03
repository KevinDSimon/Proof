"""Bakes one black-and-white stock's split film tables and film data for Proof (#391).

spektrafilm 0.3.4 has no black-and-white pipeline, so black-and-white stocks are baked
with spektrafilm's experimental branch at the grain commit, whose film stages carry one
channel for a black-and-white emulsion. Its own 3-table bake expects three channels and
fails on one, so this runs the same pipeline at the same taps and writes each table with
the one channel in all three, as Proof's film stage reads tables. Writes, into OUT_DIR:

  <film>@<version>.expose.filmtable   scene ACEScct -> film log exposure code, the same
                                      in every channel
  <film>@<version>.develop.filmtable  log exposure code -> film density code, each
                                      channel through the film's one curve
  <film>@<version>.print.filmtable    density code -> sRGB on the paper, each channel
                                      through the paper's print of that density
  <film>@<version>.film.json          the wires between them, the stock's halation and
                                      grain, and "monochrome": true
  <film>@<version>.<filter>.expose.filmtable
                                      the expose table behind each taking filter (#398)

The develop and print tables act on each channel alone, so a pixel whose channels agree,
as every pixel from the expose table does, prints as the film's one channel would. The
log exposure wire leaves out zero exposures, as scripts/film-bake.py's does.

spektrafilm uses the first channel of each per-channel setting for a one-channel emulsion;
the film data repeats it in all three. The profiles from Negs have four sublayers where
spektrafilm's grain settings give three sizes; as in Negs' engine, the fourth takes the
finest size.

A color taking filter changes only how the film is exposed (#398): spektrafilm multiplies the
film's spectral sensitivity by the glass's measured transmittance. Each filter's expose table
is coded on the open film's log exposure wire, so it shares the develop and print tables, and
is exposed more by the filter factor that brings middle gray back to where the open film puts
it, as a photographer opens up for the filter. The filters are Hoya's glass in spektrafilm's
color filter library at the grain commit, as Negs offers them.

Usage: python -I scripts/film-bake-bw.py FILM PRINT VERSION OUT_DIR WORK_DIR
  Run with a Python that imports spektrafilm at the grain commit.
"""

import copy
import importlib
import json
import os
import sys

import numpy as np

from spektrafilm.runtime.pipeline import SimulationPipeline
from spektrafilm_lut_creator import builders, cli
from spektrafilm_lut_creator.builders import (
    _CMY_FILM_FOG_HEADROOM, _DENSITY_MARGIN, _DENSITY_PROBE_RESOLUTION, _LOG_E_MARGIN,
    _round_wire_ceil, _round_wire_floor,
)
from spektrafilm_lut_creator.wires import BoundaryWires, DensityWire, LogEWire

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
film_table = importlib.import_module("film-table")

# log10 of spektrafilm's 1e-10 floor is -10; anything below -9 is a zero exposure.
_ZERO_EXPOSURE_LOG = -9.0
_RESOLUTIONS = {"expose": 33, "develop": 65, "print": 65}
_LAYER_SAMPLES = 256
# spektrafilm's camera.color_filter keys: Hoya X1 (green), X0 (yellow-green), Y2 (yellow),
# YA3 (orange) and R1 (red).
FILTERS = ["hoya_x1", "hoya_x0", "hoya_y2", "hoya_ya3", "hoya_r1"]
_MIDDLE_GRAY = 0.18


def sublayer_scales(scales, n_layers):
    """spektrafilm's sublayer sizes for n_layers, the finest repeated past three, as Negs does."""
    scales = list(scales)
    return [scales[min(layer, len(scales) - 1)] for layer in range(n_layers)]


def first(values):
    return float(np.asarray(values, dtype=float).ravel()[0])


def three(values):
    return [first(values)] * 3


def write_cube(table, path):
    """table: [n, n, n, 3] indexed [b, g, r], written red fastest."""
    n = table.shape[0]
    with open(path, "w") as f:
        f.write(f"LUT_3D_SIZE {n}\n")
        for row in table.reshape(-1, 3):
            f.write(f"{row[0]:.6f} {row[1]:.6f} {row[2]:.6f}\n")


def separable(curves, n):
    """A cube whose channel c is curves[c] of the input's channel c alone; curves: [3][n]."""
    index = np.arange(n)
    b, g, r = np.meshgrid(index, index, index, indexing="ij")
    return np.stack([curves[0][r], curves[1][g], curves[2][b]], axis=-1)


def main(film, paper, version, out_dir, work):
    os.makedirs(work, exist_ok=True)
    spec = cli._make_spec({"film_profile": film, "print_profiles": [paper], "input_color_space": "acescct",
                           "output_color_space": "srgb", "topology": "3lut", "resolution": 65})
    builder = builders.BundleBuilder(spec)
    pipeline = builder._make_pipeline(spec, paper)
    gain = builders.input_gain(spec.input_color_space, spec.exposure_ev)

    def scene(n):
        grid = builders.grid_as_image(builders.cube_grid(n), n)
        return (builders.decode_cctf(grid, spec.input_color_space) * gain).astype(np.float32)

    probe = scene(_DENSITY_PROBE_RESOLUTION)
    log_e = np.asarray(pipeline.process(probe, collect="log_e_film"), dtype=float).ravel()
    log_e = log_e[log_e > _ZERO_EXPOSURE_LOG]
    log_e_wire = LogEWire(min=_round_wire_floor(float(log_e.min()) - _LOG_E_MARGIN),
                          max=_round_wire_ceil(float(log_e.max()) + _LOG_E_MARGIN))
    density = np.asarray(pipeline.process(probe, collect="cmy_film"), dtype=float)
    d_max = _round_wire_ceil(float(density.max()) * _DENSITY_MARGIN)
    density_wire = DensityWire(d_max=(d_max,) * 3, d_min=(-_CMY_FILM_FOG_HEADROOM,) * 3)
    wires = BoundaryWires(log_e_film=log_e_wire, cmy_film=density_wire)

    def code_log_e(values):
        return np.clip((values - log_e_wire.min) / (log_e_wire.max - log_e_wire.min), 0, 1)

    def code_density(values):
        return np.clip((values + _CMY_FILM_FOG_HEADROOM) / (d_max + _CMY_FILM_FOG_HEADROOM), 0, 1)

    tables = {}
    n = _RESOLUTIONS["expose"]
    exposed = np.asarray(pipeline.process(scene(n), collect="log_e_film"), dtype=float).reshape(n, n, n)
    tables["expose"] = np.repeat(code_log_e(exposed)[..., None], 3, axis=-1)

    n = _RESOLUTIONS["develop"]
    codes = np.linspace(0, 1, n)
    log_e_in = (codes * (log_e_wire.max - log_e_wire.min) + log_e_wire.min).astype(np.float32).reshape(n, 1, 1)
    developed = np.asarray(pipeline.process(log_e_in, inject="log_e_film", collect="cmy_film"), dtype=float).ravel()
    tables["develop"] = separable([code_density(developed)] * 3, n)

    n = _RESOLUTIONS["print"]
    codes = np.linspace(0, 1, n)
    density_in = (codes * (d_max + _CMY_FILM_FOG_HEADROOM) - _CMY_FILM_FOG_HEADROOM).astype(np.float32).reshape(n, 1, 1)
    printed = np.asarray(pipeline.process(density_in, inject="cmy_film", collect="rgb_out"), dtype=float).reshape(n, 3)
    printed = np.clip(builder._encode_at_tap(printed, "rgb_out", wires, spec), 0, 1)
    tables["print"] = separable([printed[:, c] for c in range(3)], n)

    # lut_mode turns auto exposure off and zeroes exposure compensation in the digest; the
    # filming stage reads both fields when it runs, so they're set on the digested params.
    params = builder._baked[paper][0]
    middle_gray = np.full((1, 1, 3), _MIDDLE_GRAY * gain, dtype=np.float32)

    def log_e_middle_gray(pipe):
        return float(np.asarray(pipe.process(middle_gray, collect="log_e_film"), dtype=float).ravel()[0])

    open_middle_gray = log_e_middle_gray(pipeline)
    n = _RESOLUTIONS["expose"]
    for key in FILTERS:
        filtered = copy.deepcopy(params)
        filtered.camera.color_filter = key
        factor = open_middle_gray - log_e_middle_gray(SimulationPipeline(filtered))
        filtered.camera.exposure_compensation_ev = factor / np.log10(2)
        exposed = np.asarray(SimulationPipeline(filtered).process(scene(n), collect="log_e_film"),
                             dtype=float).reshape(n, n, n)
        tables[f"{key}.expose"] = np.repeat(code_log_e(exposed)[..., None], 3, axis=-1)

    for role, table in tables.items():
        cube = os.path.join(work, f"{film}.{role}.cube")
        write_cube(table, cube)
        film_table.main(cube, os.path.join(out_dir, f"{film}@{version}.{role}.filmtable"))

    with open(os.path.join(out_dir, f"{film}@{version}.film.json"), "w") as f:
        json.dump(film_data(film, log_e_wire, d_max), f, separators=(",", ":"))
        f.write("\n")


def film_data(film, log_e_wire, d_max):
    """The stock's halation and grain as spektrafilm sets them for a full render, each
    per-channel value repeated in all three channels, and its sublayer table."""
    from spektrafilm.model.density_curves import interp_density_cmy_layers_channel
    from spektrafilm.model.grain import _layer_grain_params
    from spektrafilm.runtime.params_builder import digest_params, init_params

    params = digest_params(init_params(film_profile=film))
    h, g = params.film_render.halation, params.film_render.grain
    data = params.film.data
    curve = np.asarray(data.density_curves, dtype=float)[:, 0]
    curve = curve - np.nanmin(curve)
    layers = np.asarray(data.density_curves_layers, dtype=float)[:, :, 0]  # [log E, layer]
    n_layers = layers.shape[1]
    top = float(np.nanmax(curve))
    samples = np.linspace(0, 1, _LAYER_SAMPLES) * top
    layered = interp_density_cmy_layers_channel(samples[None, :], curve, layers,
                                                params.film.info.type == "positive")[0]  # [sample, layer]
    layer_max = np.nanmax(layers, axis=0)  # [layer]

    scales = sublayer_scales(g.particle_scale_sublayers, n_layers)
    _, _, _, per_pixel = _layer_grain_params(layer_max[:, None], [first(g.density_min)], [first(g.rms_granularity)],
                                             scales, [first(g.uniformity)], 1, 1.0,
                                             density_curves_layers=layers[:, :, None])
    share = layer_max / layer_max.sum()
    coarsest = float(share[0] / per_pixel[0, 0] / scales[0])
    table = layered.T.round(5).tolist()  # [layer][sample]
    return {
        "monochrome": True,
        "logExposure": {"min": log_e_wire.min, "max": log_e_wire.max},
        "density": {"min": [-_CMY_FILM_FOG_HEADROOM] * 3, "max": [d_max] * 3},
        "halation": {
            "scatterCoreMicrometers": three(h.scatter_core_um),
            "scatterTailMicrometers": three(h.scatter_tail_um),
            "scatterTailWeight": three(h.scatter_tail_weight),
            "strength": three(h.halation_strength),
            "firstSigmaMicrometers": three(h.halation_first_sigma_um),
            "bounces": h.halation_n_bounces,
            "bounceDecay": h.halation_bounce_decay,
        },
        "grain": {
            # [layer][channel]
            "layerDensityMax": [[round(float(v), 6)] * 3 for v in layer_max],
            "layerTableTop": [round(top, 6)] * 3,
            # [channel][layer][sample]
            "layerTable": [table] * 3,
        },
        "stockGrain": {
            "rmsGranularity": three(g.rms_granularity),
            "particleAreaSquareMicrometers": [round(coarsest, 6)] * 3,
            "particleScaleLayers": scales,
            "densityMin": three(g.density_min),
            "uniformity": three(g.uniformity),
            "blurPixels": g.blur,
            "dyeCloudBlur": g.blur_dye_clouds_um,
            "sharpenSigmaPixels": g.mult_usm_sigma,
            "sharpenAmount": g.mult_usm_amount,
        },
    }


if __name__ == "__main__":
    if len(sys.argv) != 6:
        sys.exit(__doc__)
    main(*sys.argv[1:])
