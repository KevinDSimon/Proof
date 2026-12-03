"""Bakes one stock's split film tables and film data for Proof (decision 0066).

Runs spektrafilm-lut's 3-table bake, split at the film's exposure (log_e_film) and
density (cmy_film), so Proof can add halation and grain between the tables as
spektrafilm does inside its own simulation. Writes, into OUT_DIR:

  <film>@<version>.expose.filmtable   scene ACEScct -> film log exposure code
  <film>@<version>.develop.filmtable  log exposure code -> film density code
  <film>@<version>.print.filmtable    density code -> sRGB on the print paper
  <film>@<version>.film.json          the wires between them, and the stock's
                                      halation and grain parameters

One change to spektrafilm-lut's bake: its log exposure wire spans every probe
sample, including the black corner of the input cube, where the exposure is
zero and its log is spektrafilm's 1e-10 floor. That stretched the wire over 13
decades, of which the film uses 6, leaving the develop table a third of its
points. Samples at the floor are left out of the span; inputs that dark clamp to
its bottom, far below the film's fog.

A slide film (#394) is viewed itself, with no print: PRINT "scan" bakes it with
spektrafilm's scan_film, which scans the film's own densities under its viewing
illuminant, so the third table runs from the film's density to sRGB. spektrafilm-lut
has no option for it, so the bake sets it on each pipeline; the CLI still needs a
paper, which the scan leaves unused. A scanned film's single table is baked here too,
as <film>@<version>.filmtable.

Usage: python -I scripts/film-bake.py FILM PRINT VERSION OUT_DIR WORK_DIR
"""

import glob
import json
import os
import sys

import numpy as np

from spektrafilm_lut_creator import builders, cli
from spektrafilm_lut_creator.builders import (
    _DENSITY_PROBE_RESOLUTION, _LOG_E_MARGIN, _round_wire_ceil, _round_wire_floor,
)
from spektrafilm_lut_creator.wires import LogEWire

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import importlib
film_table = importlib.import_module("film-table")

# log10 of spektrafilm's 1e-10 floor is -10; anything below -9 is a zero exposure.
_ZERO_EXPOSURE_LOG = -9.0
# Resolution of each table: the exposure table is smooth, the develop and print tables
# carry the film's toe and shoulder and the paper's.
_RESOLUTIONS = {"expose": 33, "develop": 65, "print": 65}
# Samples of each channel's density in the sublayer table.
_LAYER_SAMPLES = 256


def _compute_log_e_wire(self, pipeline, spec, tap):
    n_probe = _DENSITY_PROBE_RESOLUTION
    probe_grid = builders.cube_grid(n_probe)
    probe_image_lin = builders.decode_cctf(builders.grid_as_image(probe_grid, n_probe), spec.input_color_space)
    gain = builders.input_exposure_gain(spec.input_color_space, spec.stops_above_midgray)
    probe_image_lin = (probe_image_lin * gain).astype(np.float32)
    log_e = np.asarray(pipeline.process(probe_image_lin, collect=tap), dtype=float).reshape(-1, 3)
    log_e = log_e[log_e > _ZERO_EXPOSURE_LOG]
    return LogEWire(min=_round_wire_floor(float(log_e.min()) - _LOG_E_MARGIN),
                    max=_round_wire_ceil(float(log_e.max()) + _LOG_E_MARGIN))


builders.BundleBuilder._compute_log_e_wire = _compute_log_e_wire

# The paper spektrafilm-lut is given for a scanned film; the scan doesn't use it.
_SCAN = "scan"
_UNUSED_PAPER = "kodak_portra_endura"


def _scanning_pipeline(self, spec, in_entry, out_entry, print_stock):
    """BundleBuilder._make_pipeline with scan_film set before the parameters are digested."""
    from spektrafilm.runtime.params_builder import digest_params, init_params
    from spektrafilm.runtime.pipeline import SimulationPipeline

    params = init_params(film_profile=spec.film_profile, print_profile=print_stock)
    if not params.film.is_positive:
        sys.exit(f"{spec.film_profile} is a negative; only a slide film is scanned")
    params.debug.lut_mode = True
    params.io.scan_film = True
    params.io.input_color_space = in_entry.primaries
    params.io.output_color_space = out_entry.primaries
    params.io.input_cctf_decoding = False
    params.io.output_cctf_encoding = False
    params.io.input_gamut_compress = spec.input_gamut_compress
    params.io.output_gamut_compress = spec.output_gamut_compress
    return SimulationPipeline(digest_params(params))


def bake(film, paper, resolution, work, topology="3lut"):
    out = os.path.join(work, f"{film}-{topology}-{resolution}")
    if cli.main(["build", "--film", film, "--print", paper, "--input", "acescct", "--output", "srgb",
                 "--topology", topology, "--resolution", str(resolution), "--out", out]) != 0:
        sys.exit(f"bake of {film} failed")
    bundle = glob.glob(os.path.join(out, "*", "bundle.json"))[0]
    with open(bundle) as f:
        return os.path.dirname(bundle), json.load(f)


def film_data(film, wires):
    """The stock's halation and grain parameters as spektrafilm sets them for a full render,
    and its sublayer table: for each channel's density above fog, the density of each of
    its three emulsion layers, which spektrafilm's grain is drawn from."""
    from spektrafilm.runtime.params_builder import digest_params, init_params
    from spektrafilm.model.density_curves import interp_density_cmy_layers

    params = digest_params(init_params(film_profile=film))
    h, g = params.film_render.halation, params.film_render.grain
    data = params.film.data
    curves = np.asarray(data.density_curves)
    curves = curves - np.nanmin(curves, axis=0)
    layers = np.asarray(data.density_curves_layers)
    top = np.nanmax(curves, axis=0)
    samples = np.linspace(0, 1, _LAYER_SAMPLES)[:, None] * top[None, :]  # density per channel
    layered = interp_density_cmy_layers(samples[None, :, :], curves, layers,
                                        positive_film=params.film.info.type == "positive")[0]  # sample, layer, channel
    return {
        "logExposure": {"min": wires["log_e_film"]["min"], "max": wires["log_e_film"]["max"]},
        "density": {"min": wires["cmy_film"]["d_min"], "max": wires["cmy_film"]["d_max"]},
        "halation": {
            "scatterCoreMicrometers": list(h.scatter_core_um),
            "scatterTailMicrometers": list(h.scatter_tail_um),
            "scatterTailWeight": list(h.scatter_tail_weight),
            "strength": list(h.halation_strength),
            "firstSigmaMicrometers": list(h.halation_first_sigma_um),
            "bounces": h.halation_n_bounces,
            "bounceDecay": h.halation_bounce_decay,
        },
        "grain": {
            "particleAreaSquareMicrometers": g.particle_area_um2,
            "particleScale": list(g.particle_scale),
            "particleScaleLayers": list(g.particle_scale_layers),
            "densityMin": list(g.density_min),
            "uniformity": list(g.uniformity),
            "blurPixels": g.blur,
            "dyeCloudBlur": g.blur_dye_clouds_um,
            # [layer][channel], the most each layer's density reaches.
            "layerDensityMax": np.nanmax(layers, axis=0).round(6).tolist(),
            # Channel density top, then [channel][layer][sample] densities.
            "layerTableTop": top.round(6).tolist(),
            "layerTable": layered.transpose(2, 1, 0).round(5).tolist(),
        },
    }


def main(film, paper, version, out_dir, work):
    if paper == _SCAN:
        builders.BundleBuilder._make_pipeline = _scanning_pipeline
        paper = _UNUSED_PAPER
        directory, _ = bake(film, paper, 65, work, topology="1lut")
        cube = glob.glob(os.path.join(directory, "lut_*.cube"))[0]
        film_table.main(cube, os.path.join(out_dir, f"{film}@{version}.filmtable"))
    bakes = {}
    for resolution in sorted(set(_RESOLUTIONS.values())):
        bakes[resolution] = bake(film, paper, resolution, work)
    wires = None
    for role, suffix in (("expose", "l1"), ("develop", "l2"), ("print", "l3")):
        directory, bundle = bakes[_RESOLUTIONS[role]]
        if wires is None:
            wires = bundle["wires"]
        elif wires != bundle["wires"]:
            sys.exit("bakes at different resolutions disagree on their wires")
        cube = glob.glob(os.path.join(directory, f"*_{suffix}.cube"))[0]
        film_table.main(cube, os.path.join(out_dir, f"{film}@{version}.{role}.filmtable"))
    with open(os.path.join(out_dir, f"{film}@{version}.film.json"), "w") as f:
        json.dump(film_data(film, wires), f, separators=(",", ":"))
        f.write("\n")


if __name__ == "__main__":
    if len(sys.argv) != 6:
        sys.exit(__doc__)
    main(*sys.argv[1:])
